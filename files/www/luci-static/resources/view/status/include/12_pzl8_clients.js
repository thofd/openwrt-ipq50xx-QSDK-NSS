'use strict';
'require baseclass';
'require network';
'require uci';
'require rpc';

/* 状态→概览：在线客户端列表，含有线与无线，并把每个客户端标到它真正
 * 接入的频段。
 *
 * 为什么单独做一个卡片，而不去改原生的"关联的站点"表格：
 * 这块板子的 phy 编号不稳定——一次 `wifi reload` 就会把 phy0/phy1 对调
 * （见 docs/MESH.md、docs/FINDINGS.md）。原生的 60_wifi.js 按 ubus 报上来的
 * radio 名给客户端分组，phy 一交换，5G 的客户端就被算进 2.4G 那一栏，
 * 于是"连 5G 也显示 2.4G"。
 *
 * 这里改用配置里的静态关系判定频段：
 *   wifi-iface.<sid>.device -> wifi-device.<device>.band (2g / 5g)
 * SID（default_radio0 / default_radio1）是配置文件里的固定名字，跟 phy 顺序
 * 无关；即便 ubus 的 radio/phy 被交换，映射依旧稳定。回退路径才看 ifname。
 *
 * 数据来源（与原生页面一致，不增加权限）：
 *   - luci-rpc.getDHCPLeases：全部 DHCP 客户端，有线 + 无线，带主机名/IP
 *   - network.getWifiNetworks + getAssocList：无线客户端，用于标频段/信号
 *   - network.getHostHints：主机名/IP 的补充（静态租约等）
 * 合并规则：以 DHCP 租约为基础；无线 assoclist 命中的标 2.4G/5G 并补信号，
 * 只在 assoclist 里出现的（静态 IP 无线客户端）也加进来，纯 DHCP 未命中
 * 无线的标为"有线"。
 */

var callDHCPLeases = rpc.declare({
	object: 'luci-rpc',
	method: 'getDHCPLeases',
	expect: { '': {} }
});

function pzl8BandLabel(band) {
	if (band === '2g')  return '2.4G';
	if (band === '5g')  return '5G';
	if (band === '6g')  return '6G';
	if (band === '60g') return '60G';
	if (band === 'wired') return '有线';
	return band || '?';
}

function pzl8Signal(dbm) {
	var v = parseInt(dbm, 10);
	return isNaN(v) ? '-' : v + ' dBm';
}

return baseclass.extend({
	title: '在线客户端',

	load: function() {
		return Promise.all([
			L.hasSystemFeature('wifi') ? L.resolveDefault(uci.load('wireless')) : L.resolveDefault(),
			network.getWifiNetworks(),
			L.resolveDefault(callDHCPLeases(), []),
			network.getHostHints()
		]);
	},

	render: function(data) {
		var wifiNets = data[1] || [];
		var leases = data[2] || [];
		var hosts = data[3];

		/* sid -> band 的静态映射，构建一次，poll 时复用（UCI 在会话内不变）。 */
		if (!this.bandBySid) {
			var map = {};
			for (var s = 0; s < wifiNets.length; s++) {
				var net = wifiNets[s];
				var sid = net.sid;
				var device = uci.get('wireless', sid, 'device');
				var band = device ? uci.get('wireless', device, 'band') : null;

				/* 回退 1：sid 名字里带 radio0/radio1 时按对应 device 段取 band。 */
				if (!band && typeof sid === 'string') {
					var m = sid.match(/radio(\d+)/);
					if (m)
						band = uci.get('wireless', 'radio' + m[1], 'band');
				}

				/* 回退 2：再看 ifname（wlan0/wlan1）。 */
				if (!band && net.getIfname) {
					var ifname = net.getIfname() || '';
					if (/^(wlan|ath)1/.test(ifname))
						band = '5g';
					else if (/^(wlan|ath)0/.test(ifname))
						band = '2g';
				}

				map[sid] = band;
			}
			this.bandBySid = map;
		}

		/* 先收集无线 assoclist：按 MAC 去重，频段取并集。 */
		var byMac = {};
		var tasks = [];

		for (var i = 0; i < wifiNets.length; i++) {
			(function(net, self) {
				tasks.push(L.resolveDefault(net.getAssocList(), []).then(function(list) {
					var band = self.bandBySid[net.sid];
					var ssid = (net.getActiveSSID && net.getActiveSSID()) || net.get('ssid') || '?';
					for (var k = 0; k < list.length; k++) {
						var st = list[k];
						if (!st || !st.mac)
							continue;
						var mac = String(st.mac).toUpperCase();
						if (!byMac[mac])
							byMac[mac] = { mac: mac, bands: {}, ssids: {}, signal: null, name: null, ip: null };
						if (band)
							byMac[mac].bands[band] = true;
						byMac[mac].ssids[ssid] = true;
						if (byMac[mac].signal == null && st.signal != null)
							byMac[mac].signal = st.signal;
					}
				}));
			})(wifiNets[i], this);
		}

		return Promise.all(tasks).then(L.bind(function() {
			/* 再合并 DHCP 租约：命中的补主机名/IP，未命中的标为有线客户端。 */
			for (var d = 0; d < leases.length; d++) {
				var lease = leases[d] || {};
				var mac = String(lease.macaddr || '').toUpperCase();
				if (!mac)
					continue;
				if (!byMac[mac]) {
					byMac[mac] = { mac: mac, bands: {}, ssids: {}, signal: null, name: null, ip: null };
				}
				if (!byMac[mac].name && lease.hostname)
					byMac[mac].name = lease.hostname;
				if (!byMac[mac].ip && lease.ipaddr)
					byMac[mac].ip = lease.ipaddr;
			}

			var rows = [];
			for (var mac in byMac) {
				var c = byMac[mac];

				/* host hints 作为主机名/IP 的最后补充。 */
				if (!c.name && hosts)
					c.name = hosts.getHostnameByMACAddr(mac);
				if (!c.ip && hosts)
					c.ip = hosts.getIPAddrByMACAddr(mac);

				var bandKeys = Object.keys(c.bands);
				var isWireless = bandKeys.length > 0;
				var bands = isWireless
					? bandKeys.sort().map(pzl8BandLabel).join(' + ')
					: pzl8BandLabel('wired');
				var ssids = isWireless
					? (Object.keys(c.ssids).join(', ') || '-')
					: '-';

				rows.push([
					c.name || c.ip || mac,
					c.ip || '-',
					mac,
					bands,
					isWireless ? pzl8Signal(c.signal) : '-',
					ssids
				]);
			}

			var bandOrder = { '2.4G': 0, '5G': 1, '6G': 2, '60G': 3, '有线': 4 };
			rows.sort(function(a, b) {
				var ba = bandOrder[a[3]] == null ? 99 : bandOrder[a[3]];
				var bb = bandOrder[b[3]] == null ? 99 : bandOrder[b[3]];
				return (ba - bb) || String(a[0]).localeCompare(String(b[0]));
			});

			var table = E('table', { 'class': 'table' }, [
				E('tr', { 'class': 'tr table-titles' }, [
					E('th', { 'class': 'th' }, '主机'),
					E('th', { 'class': 'th' }, 'IPv4 地址'),
					E('th', { 'class': 'th hide-xs' }, 'MAC 地址'),
					E('th', { 'class': 'th' }, '频段'),
					E('th', { 'class': 'th' }, '信号'),
					E('th', { 'class': 'th hide-xs' }, 'SSID')
				])
			]);

			for (var r = 0; r < rows.length; r++) {
				var cells = [];
				for (var cidx = 0; cidx < rows[r].length; cidx++)
					cells.push(E('td', { 'class': 'td' }, [ rows[r][cidx] ]));
				table.appendChild(E('tr', { 'class': 'tr' }, cells));
			}

			if (!rows.length)
				return E('p', {}, E('em', {}, '当前没有在线客户端'));

			return E('div', {}, [
				table,
				E('p', {}, E('em', {}, '频段取自固定的 wifi-iface → radio → band 映射，phy 编号交换时仍然准确；未命中无线关联的 DHCP 客户端标为"有线"。'))
			]);
		}, this));
	}
});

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
 * 数据来源（与原生页面一致，仅新增自有 rpcd 的邻居表读取）：
 *   - luci-rpc.getDHCPLeases：DHCP 客户端，带主机名/IP
 *   - luci.pzl8.neighbors：内核邻居表（/proc/net/arp），含静态 IP 终端。
 *     回的是 {"neighbors":[...]}——rpcd 只接受顶层 JSON 对象，插件早期直接
 *     打印数组，调用在传输层就被判成 INVALID_ARGUMENT，前端 resolveDefault
 *     又把它当成"没有邻居"吞掉了
 *   - network.getWifiNetworks + getAssocList：无线客户端，用于标频段/信号
 *   - network.getHostHints：主机名/IP 的补充（静态租约等）
 * 合并规则：DHCP 租约与邻居表并集（都按 MAC 去重）；无线 assoclist 命中的
 * 标 2.4G/5G 并补信号，未命中无线关联的（含静态 IP 终端）标为"有线"。
 */

var callDHCPLeases = rpc.declare({
	object: 'luci-rpc',
	method: 'getDHCPLeases',
	expect: { '': {} }
});

var callNeighbors = rpc.declare({
	object: 'luci.pzl8',
	method: 'neighbors'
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

/* luci.pzl8.neighbors 的回复是 {"neighbors":[...]}，不是裸数组：rpcd 只把
 * 顶层 JSON 对象转成 ubus 回复，数组会让整次调用失败。这里两种都认，万一
 * 拿到的是旧脚本（数组）也能显示。 */
function pzl8Neighbors(res) {
	if (Array.isArray(res))
		return res;

	return (res && Array.isArray(res.neighbors)) ? res.neighbors : [];
}

return baseclass.extend({
	title: '在线客户端',

	/* 所有异步读取都在 load() 里做完。概览页拿到 load() 的结果后调用
	 * render()，再把 render() 的返回值原样 dom.content() 进容器——它不会
	 * 等一个 Promise。以前 render() 返回 Promise.all(...)，卡片里显示的就
	 * 是那句 "[object Promise]" 本身，表格从来没有出现过。
	 * 因此 assoclist 这类需要等待的调用上移到这里，render() 保持纯同步。 */
	load: function() {
		return Promise.all([
			L.hasSystemFeature('wifi') ? L.resolveDefault(uci.load('wireless')) : null,
			network.getWifiNetworks(),
			L.resolveDefault(callDHCPLeases(), []),
			network.getHostHints(),
			L.resolveDefault(callNeighbors(), [])
		]).then(function(data) {
			var wifiNets = data[1] || [];

			/* 每个 SSID 一份关联表，顺序与 wifiNets 一一对应。 */
			return Promise.all(wifiNets.map(function(net) {
				if (typeof net.getAssocList != 'function')
					return [];

				return L.resolveDefault(net.getAssocList(), []).then(function(list) {
					return list || [];
				});
			})).then(function(assoc) {
				return {
					wifiNets: wifiNets,
					assoc: assoc,
					leases: data[2] || [],
					hosts: data[3] || null,
					neighbors: pzl8Neighbors(data[4])
				};
			});
		});
	},

	render: function(data) {
		if (!data)
			return null;

		var wifiNets = data.wifiNets || [],
		    assoc = data.assoc || [],
		    leases = data.leases || [],
		    hosts = data.hosts,
		    neighbors = data.neighbors || [];

		/* sid -> band 的静态映射，构建一次，poll 时复用（UCI 在会话内不变）。 */
		if (!this.bandBySid) {
			var map = {};
			for (var s = 0; s < wifiNets.length; s++) {
				var wnet = wifiNets[s];
				var sid = wnet.sid;
				var device = uci.get('wireless', sid, 'device');
				var band = device ? uci.get('wireless', device, 'band') : null;

				/* 回退 1：sid 名字里带 radio0/radio1 时按对应 device 段取 band。 */
				if (!band && typeof sid === 'string') {
					var m = sid.match(/radio(\d+)/);
					if (m)
						band = uci.get('wireless', 'radio' + m[1], 'band');
				}

				/* 回退 2：再看 ifname（wlan0/wlan1）。 */
				if (!band && wnet.getIfname) {
					var ifname = wnet.getIfname() || '';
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

		for (var i = 0; i < wifiNets.length; i++) {
			var net = wifiNets[i],
			    list = assoc[i] || [],
			    band = this.bandBySid[net.sid],
			    ssid = (net.getActiveSSID && net.getActiveSSID()) || net.get('ssid') || '?';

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
		}

		/* 再合并 DHCP 租约：命中的补主机名/IP，未命中的标为有线客户端。 */
		for (var d = 0; d < leases.length; d++) {
			var lease = leases[d] || {};
			var lmac = String(lease.macaddr || '').toUpperCase();
			if (!lmac)
				continue;
			if (!byMac[lmac])
				byMac[lmac] = { mac: lmac, bands: {}, ssids: {}, signal: null, name: null, ip: null };
			if (!byMac[lmac].name && lease.hostname)
				byMac[lmac].name = lease.hostname;
			if (!byMac[lmac].ip && lease.ipaddr)
				byMac[lmac].ip = lease.ipaddr;
		}

		/* 再合并内核邻居表：静态 IP 终端不会出现在 DHCP 租约里，但一定在
		 * ARP/邻居表中有 IP<->MAC。已在表里的只补 IP；新 MAC 直接按有线
		 * 客户端加入（无频段、无信号，稍后按"有线"显示）。 */
		for (var n = 0; n < neighbors.length; n++) {
			var nb = neighbors[n] || {};
			var nmac = String(nb.mac || '').toUpperCase();
			if (!nmac)
				continue;
			if (!byMac[nmac])
				byMac[nmac] = { mac: nmac, bands: {}, ssids: {}, signal: null, name: null, ip: null };
			if (!byMac[nmac].ip && nb.ip)
				byMac[nmac].ip = nb.ip;
		}

		var rows = [];
		for (var cliMac in byMac) {
			var c = byMac[cliMac];

			/* host hints 作为主机名/IP 的最后补充。 */
			if (!c.name && hosts)
				c.name = hosts.getHostnameByMACAddr(cliMac);
			if (!c.ip && hosts)
				c.ip = hosts.getIPAddrByMACAddr(cliMac);

			var bandKeys = Object.keys(c.bands);
			var isWireless = bandKeys.length > 0;
			var bands = isWireless
				? bandKeys.sort().map(pzl8BandLabel).join(' + ')
				: pzl8BandLabel('wired');
			var ssids = isWireless
				? (Object.keys(c.ssids).join(', ') || '-')
				: '-';

			rows.push([
				c.name || c.ip || cliMac,
				c.ip || '-',
				cliMac,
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

		return table;
	}
});

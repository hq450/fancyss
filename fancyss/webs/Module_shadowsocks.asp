<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="X-UA-Compatible" content="IE=Edge"/>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<meta HTTP-EQUIV="Pragma" CONTENT="no-cache">
<meta HTTP-EQUIV="Expires" CONTENT="-1">
<link rel="shortcut icon" href="images/favicon.png">
<link rel="icon" href="images/favicon.png">
<title id="ss_title">【科学上网】</title>
<link rel="stylesheet" type="text/css" href="index_style.css">
<link rel="stylesheet" type="text/css" href="form_style.css">
<link rel="stylesheet" type="text/css" href="css/element.css">
<link rel="stylesheet" type="text/css" href="/res/softcenter.css">
<link rel="stylesheet" type="text/css" href="/res/app/shunt-v2.css">
<link rel="stylesheet" type="text/css" href="/res/flag-emoji.css" media="print" onload="this.media='all'">
<noscript><link rel="stylesheet" type="text/css" href="/res/flag-emoji.css"></noscript>
<style type="text/css">
#FormTitle {
	table-layout: fixed;
	border: 0 !important;
	border-collapse: separate;
	border-spacing: 0;
	background: transparent !important;
	border-radius: 12px !important;
}
#FormTitle > tbody > tr > td,
#FormTitle > tr > td {
	border-radius: 12px;
	background-clip: padding-box;
}
#app[skin="ROG"] { background-color: #0b070e; }
#app[skin="TUF"] { background-color: #0e0e10; }
#app[skin="TS"], #app[skin="TX"] { background-color: #060c10; }
#app[skin="ROG"] #FormTitle,
#app[skin="TUF"] #FormTitle,
#app[skin="TS"] #FormTitle,
#app[skin="TX"] #FormTitle {
	border-radius: 0 !important;
}
#app[skin="ROG"] #FormTitle > tbody > tr > td,
#app[skin="ROG"] #FormTitle > tr > td {
	background: transparent !important;
	border: 1px solid rgba(255, 255, 255, 0.08);
	border-radius: 0;
}
#app[skin="TUF"] #FormTitle > tbody > tr > td,
#app[skin="TUF"] #FormTitle > tr > td {
	background: transparent !important;
	border: 1px solid rgba(255, 158, 27, 0.20);
	border-radius: 0;
}
#app[skin="TS"] #FormTitle > tbody > tr > td,
#app[skin="TS"] #FormTitle > tr > td,
#app[skin="TX"] #FormTitle > tbody > tr > td,
#app[skin="TX"] #FormTitle > tr > td {
	background: rgba(11, 17, 20, 0.91) !important;
	border: 1px solid rgba(46, 217, 195, 0.24);
	border-radius: 0;
}
#fss_app_v2 { width: 100%; min-width: 0; isolation: isolate; }
#fss_boot_loading { padding: 36px 16px; text-align: center; color: #9cb0bc; font-size: 13px; opacity: 0; animation: fssBootFade 0.16s ease 0.35s forwards; }
@keyframes fssBootFade { to { opacity: 1; } }
</style>
<script language="JavaScript" type="text/javascript" src="/js/jquery.js"></script>
<script language="JavaScript" type="text/javascript" src="/js/httpApi.js"></script>
<script language="JavaScript" type="text/javascript" src="/state.js"></script>
<script language="JavaScript" type="text/javascript" src="/general.js"></script>
<script language="JavaScript" type="text/javascript" src="/popup.js"></script>
<script language="JavaScript" type="text/javascript" src="/res/softcenter.js"></script>
<script defer language="JavaScript" type="text/javascript" src="/res/dns_servers.json.js?v=3.7.0"></script>
<script defer language="JavaScript" type="text/javascript" src="/res/shunt_manifest.json.js?v=3.7.0"></script>
<script defer language="JavaScript" type="text/javascript" src="/res/ss-admin.js?v=3.7.0"></script>
<script defer language="JavaScript" type="text/javascript" src="/res/ss-shunt-page.js?v=3.7.0"></script>
<script defer language="JavaScript" type="text/javascript" src="/res/app/shunt-v2.js?v=3.7.0"></script>
<script type="text/javascript">
var PKG_NAME="fancyss"
var PKG_ARCH="unknown"
var PKG_TYPE="full"
var PKG_EXTA="_debug"
var pkg_name = PKG_NAME + "_" + PKG_ARCH + "_" + PKG_TYPE + PKG_EXTA;
var ODMPID = '<% nvram_get("odmpid"); %>';
var PRODUCTID = '<% nvram_get("productid"); %>';
var MODEL = ODMPID || PRODUCTID || 'Router';
window.FSS_ENV = {
	pkgName: PKG_NAME,
	pkgArch: PKG_ARCH,
	pkgType: PKG_TYPE,
	pkgExta: PKG_EXTA,
	pkgFullName: pkg_name,
	model: MODEL,
	odmpid: ODMPID,
	productid: PRODUCTID,
	sc_skin: '<% nvram_get("sc_skin"); %>',
	lan_ipaddr: '<% nvram_get("lan_ipaddr"); %>',
	ipv6_service: '<% nvram_get("ipv6_service"); %>',
	update_gfwlist: '<% nvram_get("update_gfwlist"); %>',
	update_chnroute: '<% nvram_get("update_chnroute"); %>',
	gfwlist_numbers: '<% nvram_get("gfwlist_numbers"); %>',
	chnlist_numbers: '<% nvram_get("chnlist_numbers"); %>',
	chnroute_numbers: '<% nvram_get("chnroute_numbers"); %>',
	chnroute_ips: '<% nvram_get("chnroute_ips"); %>'
};
function menu_hook() {
	tabtitle[tabtitle.length - 1] = new Array("", "fancyss科学上网", "__INHERIT__");
	tablink[tablink.length - 1] = new Array("", "Module_shadowsocks.asp", "NULL");
}
var _fssInited = false;
function init() {
	if (_fssInited) return;
	_fssInited = true;
	var titleEl = document.getElementById('ss_title');
	if (titleEl && MODEL) titleEl.textContent = MODEL + ' - fancyss';
	if (window.fssShuntPage) fssShuntPage.init();
	if (typeof show_menu === 'function') show_menu(menu_hook);
}
document.addEventListener('DOMContentLoaded', init);
</script>
</head>
<body id="app" skin='<% nvram_get("sc_skin"); %>' onload="init();">
	<div id="TopBanner"></div>
	<div id="Loading" class="popup_bg"></div>
	<table class="content" align="center" cellpadding="0" cellspacing="0">
		<tr>
			<td width="17">&nbsp;</td>
			<td valign="top" width="202">
				<div id="mainMenu"></div>
				<div id="subMenu"></div>
			</td>
			<td valign="top">
				<div id="tabMenu" class="submenuBlock"></div>
				<table width="98%" border="0" align="left" cellpadding="0" cellspacing="0">
					<tr>
						<td align="left" valign="top">
							<table width="760px" border="0" cellpadding="5" cellspacing="0" bordercolor="#6b8fa3" class="FormTitle" id="FormTitle">
								<tr>
									<td bgcolor="#4D595D" colspan="3" valign="top">
										<div id="fss_app_v2">
											<div id="fss_boot_loading">正在加载 fancyss 界面…</div>
										</div>
									</td>
								</tr>
							</table>
						</td>
					</tr>
				</table>
			</td>
			<td width="10" align="center" valign="top"></td>
		</tr>
	</table>
	<div id="footer"></div>
</body>
</html>

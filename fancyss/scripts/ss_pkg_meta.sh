#!/bin/sh
# Package metadata is also needed by read-only update checks.
get_pkg_meta_from_file() {
	local file_path="$1"
	local field="$2"
	[ -f "${file_path}" ] || return 1
	tr -d '\r' < "${file_path}" | grep -Eo "PKG_${field}=.+" | awk -F "=" '{print $2}' | sed 's/"//g' | sed -n '1p'
}

get_pkg_meta() {
	local field="$1"
	local dbus_key="ss_basic_pkg_$(echo "${field}" | tr 'A-Z' 'a-z')"
	local value=""
	value="$(dbus get "${dbus_key}")"
	if [ -z "${value}" ];then
		value="$(get_pkg_meta_from_file /koolshare/webs/Module_shadowsocks.asp "${field}")"
	fi
	echo "${value}"
}

get_pkg_name() {
	get_pkg_meta "NAME"
}

get_pkg_arch() {
	get_pkg_meta "ARCH"
}

get_pkg_type() {
	get_pkg_meta "TYPE"
}

get_pkg_exta() {
	get_pkg_meta "EXTA"
}

get_pkg_full_name() {
	echo "$(get_pkg_name)_$(get_pkg_arch)_$(get_pkg_type)$(get_pkg_exta)"
}

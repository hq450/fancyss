#!/bin/sh
# Package metadata is also needed by read-only update checks.
get_pkg_meta_from_file() {
	local file_path="$1"
	local field="$2"
	[ -f "${file_path}" ] || return 1
	awk -F '=' -v key="var PKG_${field}" '
		{
			sub(/\015$/, "")
			if (index($0, key "=") == 1) {
				v = substr($0, length(key) + 2)
				gsub(/[";]/, "", v)
				print v
				exit
			}
		}
	' "${file_path}"
}

get_pkg_meta() {
	local field="$1"
	local lower_field="" dbus_key="" value=""
	case "${field}" in
	NAME) lower_field="name" ;;
	ARCH) lower_field="arch" ;;
	TYPE) lower_field="type" ;;
	EXTA) lower_field="exta" ;;
	*) lower_field="$(printf '%s' "${field}" | tr 'A-Z' 'a-z')" ;;
	esac
	dbus_key="ss_basic_pkg_${lower_field}"
	eval "value=\${${dbus_key}:-}"
	if [ -z "${value}" ];then
		value="$(dbus get "${dbus_key}")"
	fi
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

# Match node-tool's normalizeNodeDefaultFields before hashing or migrating a node.
def default_empty_fields:
  ({
    "0": {ss_obfs:"0"},
    "1": {rss_protocol:"origin",rss_obfs:"plain"},
    "3": {v2ray_alterid:"0",v2ray_security:"auto",v2ray_network:"tcp",
          v2ray_headtype_tcp:"none",v2ray_headtype_kcp:"none",v2ray_headtype_quic:"none",
          v2ray_grpc_mode:"multi",v2ray_network_security:"none"},
    "4": {xray_alterid:"0",xray_encryption:"none",xray_network:"tcp",
          xray_headtype_tcp:"none",xray_headtype_kcp:"none",xray_headtype_quic:"none",
          xray_grpc_mode:"gun",xray_xhttp_mode:"auto",xray_network_security:"none"},
    "6": {naive_prot:"https"}, "8": {hy2_obfs:"0"}, "9": {anytls_ai:"0"},
    "11": {mieru_transport:"TCP",mieru_mux:"MULTIPLEXING_LOW",mieru_handshake:"HANDSHAKE_STANDARD"}
  }[(.type|tostring)] // {}) as $defaults
  | reduce (($defaults+{mode:"2"})|to_entries[]) as $d (.;
      if .[$d.key]==null or .[$d.key]=="" then .[$d.key]=$d.value else . end);

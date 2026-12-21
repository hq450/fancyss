#!/usr/bin/env python3
"""B19. Use the B18 lab: NODE_TOOL BIN_DIR ANYTLS_TEST_SERVER."""
import argparse
from copy import deepcopy
import json
import os
from pathlib import Path
import re
import runpy
import sys
import tempfile

HERE=Path(__file__).resolve().parent
H=runpy.run_path(str(HERE/"shunt-chinadns.py"))
O,C,D,B,SS,TV,run=[H[k] for k in ("O","C","D","B","SS","TV","run")]
scripts=[SS.parent/"scripts/ss_dns_smartdns.sh",SS/"ss_shunt_smartdns.sh"]


def fixture(auth,caps,arch,enabled):
    doc=H["fixture"](auth,caps,arch,enabled)
    doc["capabilities"]["dnsPlan"]="smartdns"
    rules=doc["profiles"]["devices"][0]["rules"]
    rules[1]["custom_domains"]+=["deep.local.od.test","white.od.test","node.od.test",
                                 "airport.od.test","bootstrap.od.test","white.test","full:node.test"]
    return doc


def inject(name,data):
    # Only the staged test copy gets this failure trigger. The valid
    # candidate has already stopped the old core when exec fails.
    if name=="ss_shunt_cold.sh":
        start=b'./dns-core -f -p - -c "$root/dns.conf"'
        assert data.count(start)==1
        data=data.replace(start,b'''local candidate="$root/dns.conf"
        if grep -qx force-failure.test "$root/ondemand/shunt_ondemand_domains.txt"; then
            candidate="$root/missing.conf"
        fi
        ./dns-core -f -p - -c "$candidate"''')
    return data


def check_conf(cfg,six,mode):
    assert "# FSS_OD_BEGIN" in cfg and "domain-set -name shunt_od " in cfg
    assert "domain-rules /domain-set:shunt_od/ -p #4:" in cfg
    assert ("address /domain-set:shunt_od/#6" in cfg)!=six
    assert ("ipset-on-hit6" in cfg)==six
    assert "shunt_od_chnlist_noipset" in cfg
    endpoint="[2001:db8:15:2::2]" if mode.startswith("forward") else "198.51.100.99"
    assert "server-tcp "+endpoint+":39555 -group gfw -exclude-default-group -proxy fancy_proxy" in cfg
    assert "cache-size 128" in cfg


def check_reload(io,slot,cfg,after):
    assert after==cfg.replace("cache-size 128","cache-size 256") and "cache-size 256" in after
    cache=re.search(r"^cache-file (\S+)$",cfg,re.M)[1]
    assert re.fullmatch(re.escape(str(io.root)+"/"+slot)+r"/dns_od_[a-f0-9]{32}\.cache",cache)
    assert io.shell("test -s "+cache+" && echo yes")=="yes"


def client(name,qtype,proto,sport):
    if name!="ads.test":
        return H["client"](name,qtype,proto,sport)
    text=run(*H["CLIENT"],"dig","+time=4","+tries=1","+noall","+comments","+answer",
             "-b",TV+"#"+str(sport),"@192.0.2.1",name+".","A").decode()
    assert re.search("status: (NOERROR|NXDOMAIN)",text) and "ANSWER: 0" in text,text
    return []


def priority(verify,clear,v6,io,names):
    for host in ["local.od.test","white.od.test","node.od.test","airport.od.test","bootstrap.od.test"]:
        for kind in (1,28):
            verify("protected",host,kind,"udp","local",True)
    assert all("add " not in io.shell("ipset save "+st) for st in names.values())
    for kind in (1,28):
        use=kind==1 or v6
        verify("nested","deep.local.od.test",kind,"tcp","socks" if use else "",use)
    clear('empty')


def execute(io,p,events,doc,scope,mode):
    r=H["case"](io,p,events,doc,scope,mode,globals())
    start=scope["scope"]["first"]
    old=C["message"](p,"status")
    slot=old["slot"]
    meta=io.info(slot)["meta"]
    def transition(phase,name,proto,index,proxy):
        actual=client(name,1,proto,start+index)
        assert actual==(sorted(H["TARGETS"][1]) if proxy else H["DIRECT"][1])
        saved=io.shell("ipset save "+meta["v4"]["sets"]["shunt_od_dyn"])
        ips=sorted(line.split()[2] for line in saved.splitlines() if line.startswith("add "))
        assert ips==(actual if proxy else [])
        r.setdefault("transitions",[]).append(dict(phase=phase,name=name,transport=proto,qtype=1,
                                                 answer=actual,members={"1":ips}))
    bad=deepcopy(doc)
    bad["profiles"]["devices"][0]["rules"][1]["custom_domains"].append("force-failure.test")
    io.store(scope,bad)
    failed=C["message"](p,"start")
    assert failed["status"]=="rolled_back" and failed["stamp"]==old["stamp"],failed["status"]
    assert C["message"](p,"status")["status"]=="healthy"
    H["edit_set"](io,meta["v4"]["sets"]["shunt_od_dyn"],"empty")
    transition("rollback","udp.od.test","udp",66,True)
    r["flows"].append(O["expect_route"](io,slot,meta,TV,start+110,22,"proxy2"))
    r["rollback"]=True
    changed=deepcopy(doc)
    changed["profiles"]["devices"][0]["rules"][1]["custom_domains"]=["replacement.test"]
    io.store(scope,changed)
    now=C["message"](p,"start")
    assert now["status"]=="started" and now["stamp"]!=old["stamp"]
    slot=now["slot"]
    meta=io.info(slot)["meta"]
    for family,key in (("v4","shunt_od_dyn"),("v6","shunt_od_dyn6")):
        if meta[family]:
            assert "add " not in io.shell("ipset save "+meta[family]["sets"][key])
    transition("removed","udp.od.test","udp",67,False)
    r["flows"].append(O["expect_route"](io,slot,meta,TV,start+111,22,"direct"))
    transition("replacement","replacement.test","tcp",68,True)
    r["flows"].append(O["expect_route"](io,slot,meta,TV,start+112,22,"proxy2"))
    r["replacement"]=True
    io.isolated()
    return r


def stale_config(filename,domains,saved,ipv4_only):
    # Deliberately re-use the old cache even across families. Normal builds
    # use a different cache file, so this probes the core's AAAA gate.
    domains.write_text("-.only.test\n")
    sets="#4:od4" if ipv4_only else "#4:od4,#6:od6"
    filename.write_text(f"""bind 192.0.2.1:53
bind-tcp 192.0.2.1:53
server 198.51.100.99:39556 -group gfw
speed-check-mode none
dualstack-ip-selection no
domain-set -name shunt_od -file {domains}
domain-rules /domain-set:shunt_od/ -p {sets} -c none -n gfw
ipset-on-hit4 od4
cache-size 128
cache-persist yes
cache-file {saved}
prefetch-domain no
serve-expired no
log-file {saved.parent}/stale.log
""" + ("address /domain-set:shunt_od/#6\n" if ipv4_only else "ipset-on-hit6 od6\n"))
    return ["-f","-p","-","-c",filename]


def main():
    parser=argparse.ArgumentParser()
    for name in ("node","bins","anyserver"):
        parser.add_argument(name,type=lambda s:Path(s).resolve(strict=True))
    opt=parser.parse_args()
    if not __debug__:raise SystemExit("assertions required")
    if os.getpid()!=1 or os.environ.get("FSS_B19")!="isolated":
        os.execvpe("unshare",["unshare","-Urnpf","--mount-proc",sys.executable,"-BS",__file__,*sys.argv[1:]],
                   dict(os.environ,FSS_B19="isolated"))
    os.umask(0o077)
    iface="b15c00000019"
    D["lab"](iface,"b15w00000019")
    for name,af in (("black_list","inet"),("black_list6","inet6")):
        run("ipset","create",name,"hash:ip","family",af)
    results=[]
    with tempfile.TemporaryDirectory(dir="/tmp") as d:
        tmp=Path(d)
        with H["authorities"](tmp) as events,C["services"](tmp,opt.bins,opt.anyserver,dns=True) as auth:
            H["stale_import"](tmp,opt.bins/"smartdns",events,stale_config)
            for path in ("direct","forward"):
                for enabled in (True,False):
                    doc=fixture(auth,D["CAPS"],"mtk",enabled)
                    scope=C["scope"](iface,62000+len(results)*150)
                    results.append(H["trial"](opt,scope,events,doc,path,globals()))
    print(json.dumps(dict(ok=True,staleImport=True,results=results)))

if __name__=="__main__":
    main()

package main

import (
	"os"
	"path/filepath"
	"testing"

	geo "github.com/v2fly/v2ray-core/v5/app/router/routercommon"
)

func TestPreserveTextRules(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "sample.txt")
	write := func(text string) {
		t.Helper()
		if err := os.WriteFile(path, []byte(text), 0644); err != nil {
			t.Fatal(err)
		}
	}
	write("domain:example.org\nfull:sub.example.org\nkeyword:example\n")
	table, err := compile("site", dir)
	if err != nil {
		t.Fatal(err)
	}
	rules := table.(*geo.GeoSiteList).Entry[0].Domain
	if len(rules) != 3 || rules[0].Type != geo.Domain_RootDomain || rules[1].Type != geo.Domain_Full || rules[2].Type != geo.Domain_Plain {
		t.Fatalf("domain rules lost or retyped: %v", rules)
	}
	write("192.0.2.0/25\n192.0.2.128/25\n2001:db8::/64\n")
	table, err = compile("ip", dir)
	if err != nil {
		t.Fatal(err)
	}
	cidrs := table.(*geo.GeoIPList).Entry[0].Cidr
	if len(cidrs) != 3 || cidrs[0].Prefix != 25 || cidrs[1].Prefix != 25 || cidrs[2].Prefix != 64 {
		t.Fatalf("prefix boundaries lost: %v", cidrs)
	}
	write("# no active rules\n")
	if _, err := compile("ip", dir); err == nil {
		t.Fatal("accepted an empty category")
	}
}

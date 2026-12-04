// Build Xray-compatible tables without folding overlapping rules or adjacent
// prefixes. Each normalized text record is also one record in the UI and DAT.
package main

import (
	"bufio"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"strings"

	geo "github.com/v2fly/v2ray-core/v5/app/router/routercommon"
	"google.golang.org/protobuf/proto"
)

var domainTypes = map[string]geo.Domain_Type{
	"domain": geo.Domain_RootDomain, "full": geo.Domain_Full, "keyword": geo.Domain_Plain,
}

func readCategory(path string, add func(string) error) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	scan := bufio.NewScanner(f)
	count := 0
	for line := 1; scan.Scan(); line++ {
		value, _, _ := strings.Cut(scan.Text(), "#")
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if err := add(value); err != nil {
			return fmt.Errorf("%s:%d: %w", path, line, err)
		}
		count++
	}
	if err := scan.Err(); err != nil {
		return err
	}
	if count == 0 {
		return fmt.Errorf("%s: empty category", path)
	}
	return nil
}

func compile(family string, dir string) (proto.Message, error) {
	files, err := filepath.Glob(filepath.Join(dir, "*.txt"))
	if err != nil {
		return nil, err
	}
	if len(files) == 0 {
		return nil, fmt.Errorf("no category files in %s", dir)
	}
	sites, ips := &geo.GeoSiteList{}, &geo.GeoIPList{}
	for _, path := range files {
		code := strings.ToUpper(strings.TrimSuffix(filepath.Base(path), ".txt"))
		switch family {
		case "site":
			site := &geo.GeoSite{CountryCode: code}
			err = readCategory(path, func(s string) error {
				prefix, value, _ := strings.Cut(s, ":")
				kind, ok := domainTypes[prefix]
				if !ok || value == "" {
					return fmt.Errorf("invalid domain rule %q", s)
				}
				site.Domain = append(site.Domain, &geo.Domain{Type: kind, Value: value})
				return nil
			})
			sites.Entry = append(sites.Entry, site)
		case "ip":
			entry := &geo.GeoIP{CountryCode: code}
			err = readCategory(path, func(s string) error {
				p, err := netip.ParsePrefix(s)
				if err != nil {
					addr, addrErr := netip.ParseAddr(s)
					if addrErr != nil {
						return err
					}
					p = netip.PrefixFrom(addr, addr.BitLen())
				}
				if p != p.Masked() {
					return fmt.Errorf("non-network CIDR %q", s)
				}
				entry.Cidr = append(entry.Cidr, &geo.CIDR{Ip: p.Addr().AsSlice(), Prefix: uint32(p.Bits())})
				return nil
			})
			ips.Entry = append(ips.Entry, entry)
		default:
			return nil, fmt.Errorf("unknown family %q", family)
		}
		if err != nil {
			return nil, err
		}
	}
	if family == "site" {
		return sites, nil
	}
	return ips, nil
}

func run() error {
	if len(os.Args) != 4 {
		return fmt.Errorf("usage: geodata site|ip source-dir output.dat")
	}
	table, err := compile(os.Args[1], os.Args[2])
	if err != nil {
		return err
	}
	data, err := proto.MarshalOptions{Deterministic: true}.Marshal(table)
	if err != nil {
		return err
	}
	return os.WriteFile(os.Args[3], data, 0644)
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

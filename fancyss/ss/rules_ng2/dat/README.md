# Packaged geodata

Rebuild both tracked DAT files from the normalized category files with `scripts/build_geodata_fancyss.sh`. Run `scripts/update_geodata_assets.sh --no-fetch` to rebuild the DAT files, preset counts, frontend manifest and package mirror together.

The compiler uses the pinned V2Ray protobuf types in `scripts/geodata/go.mod`. Each active text rule produces one record, including full domains covered by a suffix and adjacent CIDRs. See [the asset format](../README.md).

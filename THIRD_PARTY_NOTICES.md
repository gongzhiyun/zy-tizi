# Third-party notices

Tizi source code and Tizi executables (`Tizi` and `TiziProxyHelper`) use the [MIT + No Capture License (MITNC-1.1)](./LICENSE).

## License boundary

Release distributions (`Tizi.app` and `.dmg` installers) bundle three independent third-party open-source components alongside Tizi as an aggregate package. The `MITNC-1.1` license and its exclusions apply only to Tizi. They do not apply to `sing-box`, `sing-geosite`, or `sing-geoip`. Each bundled third-party component remains governed solely by its upstream license without additional `MITNC-1.1` restrictions.

## Bundled components and corresponding source

`scripts/fetch-vendor.sh` downloads unmodified upstream binaries and precompiled rule sets for release packaging:

| Component | Upstream license | Bundled files and usage | Corresponding source |
| :--- | :--- | :--- | :--- |
| [sing-box](https://github.com/SagerNet/sing-box) | GNU General Public License v3.0 or later (`GPL-3.0-or-later`), with the upstream branding clause in `LICENSE` | External executable at `Contents/Resources/bin/sing-box`, run as a separate child process. | Default `v1.14.10` source archive at [SagerNet/sing-box v1.14.10](https://github.com/SagerNet/sing-box/archive/refs/tags/v1.14.10.tar.gz) and [tag tree](https://github.com/SagerNet/sing-box/tree/v1.14.10). |
| [sing-geosite](https://github.com/SagerNet/sing-geosite) | GNU General Public License v3.0 or later (`GPL-3.0-or-later`) | Precompiled rule sets (`geosite-cn.srs`, `geosite-private.srs`, and `geosite-category-ads-all.srs`) in `Contents/Resources/rules/`, optionally updated online. | Source repository at [SagerNet/sing-geosite](https://github.com/SagerNet/sing-geosite) and precompiled files on the [rule-set branch](https://github.com/SagerNet/sing-geosite/tree/rule-set). |
| [sing-geoip](https://github.com/SagerNet/sing-geoip) | GNU General Public License v3.0 or later (`GPL-3.0-or-later`) | Precompiled GeoIP rule set (`geoip-cn.srs`) in `Contents/Resources/rules/`, optionally updated online. | Source repository at [SagerNet/sing-geoip](https://github.com/SagerNet/sing-geoip) and precompiled files on the [rule-set branch](https://github.com/SagerNet/sing-geoip/tree/rule-set). |

## Bundled license files

Every built `Tizi.app` includes copies of these license and notice files in `Contents/Resources/Licenses/`:

- `Tizi-LICENSE.txt` contains the full `MITNC-1.1` license for Tizi.
- `THIRD_PARTY_NOTICES.md` contains this notice document.
- `GPL-3.0.txt` contains the full GNU General Public License v3.0 text.
- `sing-box-LICENSE.txt` contains the upstream `sing-box` copyright notice and branding clause.
- `sing-geosite-LICENSE.txt` contains the upstream `sing-geosite` copyright notice.
- `sing-geoip-LICENSE.txt` contains the upstream `sing-geoip` copyright notice.

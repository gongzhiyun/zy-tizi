# Third-Party Notices

Tizi source code is licensed under the MIT + No Capture License (MITNC-1.1) (see [LICENSE](./LICENSE)).

Release distributions bundle the following third-party open-source components, which remain governed by their respective upstream licenses:

## sing-box
- Project: https://github.com/SagerNet/sing-box
- License: GNU General Public License v3.0 or later (with additional restrictions per upstream `LICENSE`)
- Usage: Bundled as an external executable (`Contents/Resources/bin/sing-box`) and invoked as a separate child process.

## sing-geosite
- Project: https://github.com/SagerNet/sing-geosite
- Usage: Precompiled `.srs` rule sets bundled in `Contents/Resources/rules/` and optionally refreshed online.

## sing-geoip
- Project: https://github.com/SagerNet/sing-geoip
- Usage: Precompiled `.srs` GeoIP rule sets bundled in `Contents/Resources/rules/` and optionally refreshed online.

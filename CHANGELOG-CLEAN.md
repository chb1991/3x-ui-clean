## v3.13.5 (2026-12-30)

- **Upstream Release** [MHSanaei/3x-ui v3.13.5](https://github.com/MHSanaei/3x-ui/releases/tag/v3.13.5) at `8557685aa14feee51c69e1668890678bd0292380`.
- **Bundled Xray-core** `v26.12.22`. License GPL v3.0.
- Refreshed `patches/callsites.patch` (`patches/PATCH_BASE` = `v3.13.5`) and updated the `panel.go` self-update guard in `patches/apply-clean.sh` for the refactored `githubReleaseBaseURL` variable. Panel and CLI updates continue to target `chb1991/3x-ui-clean`.
- Updated `tests/runtime-smoke.sh` to match upstream's HTTP 200 login-page behavior on protected SPA paths while verifying non-HTML 404 and zero ad/sponsor markup.
- Ported upstream `install.sh` / `update.sh` hardening into Clean maintenance scripts: compact GitHub API JSON `tag_name` parsing and release tag validation, container-image in-place update refusal (`XUI_IN_DOCKER=true` or unitless containers), and optional PostgreSQL maintenance / IP SSL renewal runner refresh on upgrade.

### SHA256 Checksums
```text
345cbf3ff52d5bbb688eca8611ec70a52420688f7bc8f862a0dbd4b861bd4ad6  3x-ui-clean-v3.13.5-linux-amd64-offline.tar.gz
5adcd5d5ab2627fe4bd5ad4b1512774a7fd2c8846eef806eb8832b2d5b3c8532  3x-ui-clean-v3.13.5-linux-arm64-offline.tar.gz
dd1ec9b86768d84e01a9a72adacac0a768b8496e048054b29809f8b9e40b10da  3x-ui-clean-v3.13.5-source.tar.gz
cadde3d3a8a4d71738e5eb4ead79ab3f121d8945d9e08cab63050fd9d028b4bd  x-ui-linux-amd64.tar.gz
af6ed53b4222e902d04bbeb601361706529196a91e930c1c91458a51175ac319  x-ui-linux-arm64.tar.gz
```

## v3.13.0 (2026-12-23)

- **Upstream Release** [MHSanaei/3x-ui v3.13.0](https://github.com/MHSanaei/3x-ui/releases/tag/v3.13.0) at `522ad1e4b1da642e3acb3c22af0e920b585ca5ce`.
- **Bundled Xray-core** `v26.12.22`. License GPL v3.0.
- Rebased the Clean patch on the new sidebar, nested page styles and OpenAPI security declarations. Verify the removed public sponsor route is absent from the generated API contract. Panel and CLI updates use `chb1991/3x-ui-clean`.
- Exercise both runtime preservation and explicit runtime upgrades, including recovery of the original Xray binary. Run the repeat migration while the panel is stopped to respect its maintenance lock.

### SHA256 Checksums
```text
6ba3d6338177c4159558c52d37f7d16742a065c3da4f2a00d8815a294fb0fbe8  3x-ui-clean-v3.13.0-linux-amd64-offline.tar.gz
2bbdcb73a82bcaa35759187aaec6208e72797481ae7b9004fcb2e829bc328dcc  3x-ui-clean-v3.13.0-linux-arm64-offline.tar.gz
525dc914ab1ee683b2801fe29d86dbcb10216a7b19620c3400846cddcbe39892  3x-ui-clean-v3.13.0-source.tar.gz
31f5f210e54a98232af29867d0c4449dd7b4ca9736bf1f5612eff679f5678d76  x-ui-linux-amd64.tar.gz
a064eb1c1c28f62e999f7cb23290109cdb7b826c93ccc07d663de9fee2fde07d  x-ui-linux-arm64.tar.gz
```

## v3.12.0 (2026-11-30)

- **Upstream Release**: [`MHSanaei/3x-ui@v3.12.0`](https://github.com/MHSanaei/3x-ui/releases/tag/v3.12.0)
- **Upstream Commit**: `0ed4e0355cf1fe94a396d60cb637745a2ded28ec`
- **Bundled Xray-core**: `v26.11.9` (strictly extracted from upstream `.github/workflows/release.yml`, no fallback)
- **License**: GNU GPL v3.0
- **Modifications Applied**:
  - Regenerated minimal 9-file `--full-index` `patches/callsites.patch` against upstream `v3.12.0` (`patches/PATCH_BASE`), preserving all official v3.12.0 features (including native MCP, API token scopes & security controls, REALITY, VLESS, Hysteria2, TUIC, theme-mode login updates, and egress-proxy panel updates).
  - Removed all 11 dedicated sponsor/ad files (`patches/remove-files.txt`), backend `/sponsors` & `/sponsors/logo/:name` routes, frontend sponsor slots/page/menu/Donate button; moved dead sponsor CSS (`AppSidebar.css`, `LoginPage.css`, `page-shell.css`), Vite `/sponsors` proxy entry, OpenAPI/Zod sponsor entries, and dead sponsor/donate i18n keys across all 14 locale files to context-independent semantic cleanup in `patches/apply-clean.sh` to minimize future upstream merge conflicts.
  - Redirected in-panel & CLI self-updater (`panel.go`, `x-ui.sh`, `update.sh`, `install.sh`) to `chb1991/3x-ui-clean`; added `XUI_UPDATE_PROXY` egress-proxy support in `scripts/update.sh` / `update.sh`, fixed `_is_xui_running()` in `scripts/{backup,rollback,update}.sh` to match `/proc/*/exe` against `${xui_folder}/x-ui` instead of `pgrep -x x-ui` (preventing `/usr/bin/x-ui rollback` / `backup` from self-matching), and added `systemctl reset-failed x-ui` before restarting on rollback/upgrade (preventing Debian 13 `StartLimitBurst` from blocking auto-rollback after a crash-looping upgrade).
  - Unified PR verification and release pipelines (`build-clean.yml`, `e2e-clean.yml`, `prepare-upstream.sh`, `xray-core.sh`, `build-package.sh`), fixed shallow/partial-clone `git apply --3way` missing-blob failures, added automated GitHub Issue alerts on upstream incompatibility (`notify-incompatible`), gated Release Latest promotion on complete asset upload + SHA256 verification, and added full Debian 12/13 × AMD64/ARM64 systemd E2E install/upgrade/migration/rollback gates.

### SHA256 Checksums
```text
3c5ef2a5f1690b24490b893c81729242f5794275a6d97a1f178eb0769a8d39b8  3x-ui-clean-v3.12.0-linux-amd64-offline.tar.gz
1fcbcb50be7448888ad81581c25e2e40224c2ec13741381193568de021bc0780  3x-ui-clean-v3.12.0-linux-arm64-offline.tar.gz
a460e0f74631c0e3d14eeffc067f790e251b6db59fa166cdf54b6f960ec91668  3x-ui-clean-v3.12.0-source.tar.gz
2a3149bb8c89e776f08cd93bc403459dbda6f3554143d09efd9b4054d2a12210  x-ui-linux-amd64.tar.gz
8d0e659f7c04275e250fd937650c8d69000900aa75aab952d4ce1a17cdeb3d3f  x-ui-linux-arm64.tar.gz
```

## v3.11.0 (2026-11-17)

- **Upstream Release**: [`MHSanaei/3x-ui@v3.11.0`](https://github.com/MHSanaei/3x-ui/releases/tag/v3.11.0)
- **Upstream Commit**: `c621ba9014a6aa21fd7c9ecf45655e44e24ebf13`
- **License**: GNU GPL v3.0
- **Modifications Applied**:
  - Removed sponsor/ad backend service (`internal/web/service/panel/sponsor.go`) and outbound requests to `MHSanaei/sponsors`.
  - Removed `/sponsors` and `/sponsors/logo/:name` public endpoints from `internal/web/controller/index.go`.
  - Removed frontend sponsor slots (`LoginPage.tsx`, `IndexPage.tsx`), `/sponsors` route & menu entry (`panelRoutes.tsx`), and sidebar Donate link (`AppSidebar.tsx`).
  - Redirected in-panel & CLI self-updater (`panel.go`, `x-ui.sh`, `update.sh`, `install.sh`) to `chb1991/3x-ui-clean`.

### SHA256 Checksums
```text
e98a7439e5dee03382040b6e2ac7d7c5f58c06780763ba3800d533f6aa92031e  3x-ui-clean-v3.11.0-linux-amd64-offline.tar.gz
c67726de398a92c9c5157a4fe2c376adde929c6850abb14c0c4e27fb14a4bd66  3x-ui-clean-v3.11.0-linux-arm64-offline.tar.gz
a7de15a28e85f4a6a97a6e02a87ec079ff51cf3fb7d8aebf576b25d12f36c121  3x-ui-clean-v3.11.0-source.tar.gz
2061d9d51e73f3b06417a12f52ba1794a8c557d2c3f80795c956ef2ac0c6d577  x-ui-linux-amd64.tar.gz
abab1e7b766d852da65195c0037992dc1e1c414c59c9b152f3000c7838d3db2a  x-ui-linux-arm64.tar.gz
```

# 3X-UI Clean — Modification & Sync Changelog

This file records the upstream `MHSanaei/3x-ui` release version, commit hash, and exact modifications applied in each `3x-ui-clean` release in compliance with **GNU General Public License v3.0 (Section 5a)**.

---

## v3.11.0 (Initial Baseline)

- **Upstream Release**: [`MHSanaei/3x-ui@v3.11.0`](https://github.com/MHSanaei/3x-ui/releases/tag/v3.11.0)
- **Upstream Commit**: `c621ba9014a6aa21fd7c9ecf45655e44e24ebf13`
- **License**: GNU GPL v3.0
- **Modifications Applied**:
  1. Removed backend sponsor/ad fetching service (`internal/web/service/panel/sponsor.go`, `sponsor_test.go`) and all outbound HTTP requests to `raw.githubusercontent.com/MHSanaei/sponsors`.
  2. Removed public `/sponsors` and `/sponsors/logo/:name` routes and handlers from `internal/web/controller/index.go` and route contract tests (`internal/web/routes_contract_test.go`).
  3. Removed `"Sponsor"` and `"SponsorList"` from OpenAPI/Zod codegen allowlist (`tools/openapigen/main.go`) and API documentation (`frontend/src/pages/api-docs/endpoints.ts`).
  4. Removed frontend sponsor components (`frontend/src/components/sponsor/*`), sponsor page (`frontend/src/pages/sponsors/*`), query hook (`frontend/src/api/queries/useSponsorsQuery.ts`), and localStorage helper (`frontend/src/lib/sponsors.ts`).
  5. Removed sponsor slots from `LoginPage.tsx` and `IndexPage.tsx`, removed `/sponsors` navigation entry from `panelRoutes.tsx` and `CommandPalette.tsx`, and removed `DonateButton` (`donate.sanaei.dev`) from `AppSidebar.tsx`.
  6. Redirected in-panel and CLI self-update endpoints (`internal/web/service/panel/panel.go`, `x-ui.sh`, `update.sh`, `install.sh`) to `chb1991/3x-ui-clean` so future updates never revert to the ad-supported build.

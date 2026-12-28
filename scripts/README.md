# AXERP scripts

## Upstream sync and release

From a clean checkout of `version-16`, run:

```bash
scripts/sync_upstream.sh latest --auto-resolve-brand-only
```

`latest` resolves to the highest stable ERPNext `v16.X.Y` tag. The script
fetches that tag and `origin/version-16`, creates
`sync/upstream-<tag>`, and merges upstream. `--auto-resolve-brand-only`
automatically accepts the upstream side only when AXERP's conflicting file is
equivalent to the prior upstream file after branding. Other conflicts stop the
script for manual review; resolve them, then run:

```bash
scripts/sync_upstream.sh <upstream-tag> --finish
```

On completion, the script:

1. Updates the ERPNext base version and matching image tag in
   `docker/Dockerfile`.
2. Runs `smart_rename.py` to reapply AXERP branding and fork metadata.
3. Formats changed Python files with Ruff 0.2.0 when `uvx` is installed.
4. Checks that the ERPNext Integrations module name is preserved.
5. Prepends an entry to `AXERP_CHANGELOG.md`, commits the sync, and creates a
   local `<upstream-tag>-axerp` tag.

The sync script does **not** run `inject_copyright.sh`, either broken-newline
repair script, the asset repair script, or `deploy.sh`. It does not build the
Docker image or publish the branch/tag unless `--push` is supplied. Copyright
injection and newline repair are separate maintenance operations; review their
diffs before using them on a release.

For example, after a sync completes, build locally with:

```bash
docker build --platform linux/amd64 -f docker/Dockerfile \
  -t axerp:<upstream-tag>-axerp .
```

Inspect the branch and image before publishing. To push the sync branch and
tag, rerun the sync command with `--push` only if the script has not already
completed, or push the completed branch and tag explicitly:

```bash
git push -u origin sync/upstream-<upstream-tag>
git push origin refs/tags/<upstream-tag>-axerp
```

## Script reference

| Script | Purpose | Runs during upstream sync? |
| --- | --- | --- |
| `sync_upstream.sh` | Merge an ERPNext release into an isolated sync branch, rebrand, update Docker version/changelog, commit, and tag. | Entry point |
| `sync_upstream_helpers.py` | Conflict classification, Dockerfile version update, changelog generation, and integrations-name check. | Yes |
| `smart_rename.py` | Apply AXERP branding and fork-specific metadata/logo updates. | Yes |
| `inject_copyright.sh` | Prepend AXERP copyright headers to Python and JavaScript files. | No |
| `fix_broken_newlines.py` | Repair certain broken JavaScript string literals. | No; run only when investigating known corruption. |
| `fix_broken_py_newlines.py` | Repair certain broken Python string literals. | No; run only when investigating known corruption. |
| `axerp-fix-assets-json.sh` | Rebuild deployed app assets, synchronize them between containers, reload/clear caches, and check asset URLs. | No; post-deploy operation. |
| `deploy.sh` | Build/push/deploy AXERP using the configured AWS infrastructure. | No; deployment operation. |
| `create_insights_stats.py` | Create or validate Insights website/user statistics workbooks. | No; run explicitly in a configured Frappe site. |

The two `fix_broken_*` repair scripts modify files in place. Review their
changes carefully; do not run them as routine sync steps.

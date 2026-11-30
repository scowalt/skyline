# Skyline agent rules

| Rule | Enforced by |
| --- | --- |
| Production changes ship only through GitHub Actions on `main`: no deploys or TestFlight uploads from a workstation | `worker/package.json` `deploy` exits unless `GITHUB_ACTIONS=true`; `scripts/release` is deleted; `deploy-worker.yml` and `testflight.yml` are the only release paths. No Cloudflare token for Skyline remains on beegent; it lives only in the GitHub `production` environment. |
| Every change lands on `origin/main` through a PR | The `production` and `testflight` environments accept only `main`. |

# cal-diy-selfhost

A container image of [Cal.diy](https://github.com/calcom/cal.diy) (the MIT-licensed open-source
Cal.com) for a private, Google-only deployment, built from a pinned upstream commit with a few small
patches, smoke-tested, and published to GHCR:

```
ghcr.io/dillonbrowne/cal-diy:<YYYY.MM.DD>.<run>    # pin the digest from the build's summary
```

Upstream publishes no Cal.diy image (Cal.com went closed source in April 2026, and the last official
image, `calcom/cal.com:v6.2.0`, is frozen), so this repository builds one.

## What's here

| Path | What |
|---|---|
| `upstream/` | Git submodule: calcom/cal.diy, pinned to one commit. |
| `patches/0001-google-only-login.patch` | With `LUXUS_GOOGLE_ONLY_LOGIN=1` at run time: no password or magic-link sign-in (only the identity providers, i.e. Google), no password setup wizard (`/auth/setup`, `/api/auth/setup`), no password reset (`/api/auth/forgot-password`), and a login page with only the Google button. With an empty database the login page no longer redirects to the setup wizard: the first person to sign in with Google becomes the first user. Unset the variable to get upstream's behaviour back. It also lists the variable in `turbo.json`'s `globalEnv`: `yarn start` runs through Turborepo, which hands the app only the variables listed there. |
| `patches/0002-dockerfile.patch` | Runs the image as the unprivileged `node` user (uid 1000), owning `/calcom` and its files; passes `NEXT_PUBLIC_DISABLE_SIGNUP` to the build (upstream's Dockerfile has no `ARG` for it, so it was never set); turns off Next.js's and Turborepo's telemetry. |
| `build-args.env` | Build arguments: the public URL (baked in, so start.sh never rewrites `.next/` at start-up), sign-up disabled, telemetry off, the build's Node heap. No secrets: every secret is a run-time variable. |
| `smoke-test.sh` | Runs inside the built image against an empty Postgres: migrations and start-up, Google as the only provider, no password field, setup/reset/sign-up refused, non-root. |
| `.github/workflows/build.yml` | Applies the patches, builds, smoke-tests; on `main`, publishes. |
| `.github/dependabot.yml` | Weekly upstream bump; monthly action bumps. |

Cal.diy's own docs say it is meant for personal, non-production use. This image is for a small,
staff-only deployment behind an identity-aware proxy, which signs everyone in with Google before they
reach Cal at all.

## Running it

The image is upstream's, so upstream's run-time variables apply (`.env.example` in `upstream/`). The
ones this build depends on:

| Variable | Value |
|---|---|
| `LUXUS_GOOGLE_ONLY_LOGIN` | `1` for Google-only login (patch 0001). A new run-time variable of your own must also go in `turbo.json`'s `globalEnv`, or Turborepo drops it before the app starts. |
| `GOOGLE_LOGIN_ENABLED`, `GOOGLE_API_CREDENTIALS` | `true`, and the OAuth client as `{"web":{"client_id":…,"client_secret":…}}`. Use an **Internal** consent screen, so only your Workspace's accounts can sign in: Cal.diy creates an account for any Google user that completes sign-in. Redirect URIs: `/api/auth/callback/google` and `/api/integrations/googlecalendar/callback`. |
| `NEXT_PUBLIC_WEBAPP_URL`, `NEXTAUTH_URL` | The baked URL (`build-args.env`). A different value makes start.sh rewrite `.next/`, which needs a writable filesystem. |
| `DATABASE_URL`, `DATABASE_DIRECT_URL`, `DATABASE_HOST` | Postgres 13 or newer. `DATABASE_HOST` (`host:port`) is what start.sh waits for. |
| `NEXTAUTH_SECRET`, `CALENDSO_ENCRYPTION_KEY` | Random; the encryption key is 32 characters and encrypts stored credentials, so never rotate it. |
| `CRON_SECRET`, `CRON_API_KEY` | Random. Nothing runs Cal's background work unless something calls `/api/tasks/cron` (every minute, `Authorization: Bearer $CRON_SECRET`) and the `/api/cron/*` routes (upstream's `apps/web/vercel.json` has the schedules). |

Every start runs `prisma migrate deploy` (Prisma serialises concurrent runs with an advisory lock)
and the app-store seed, then `yarn start` on port 3000. `/api/version` is a cheap health check.

Cal's own two-factor authentication goes through the password provider, which patch 0001 removes:
leave it off, and rely on Google's.

## Staying current

Dependabot moves `upstream/` to the head of calcom/cal.diy's `main` every Monday. Its pull request
runs the whole build: the patches must apply, the image must build, and the smoke test must pass.
Merge it when it's green; `main` then publishes a new dated tag, and the deployment picks that up by
digest.

### When a patch stops applying

The pull request's "Apply patches" step fails and names the patch. On that branch:

```sh
git submodule update --init upstream
cd upstream
git apply --3way ../patches/0001-google-only-login.patch   # resolve the conflicts it leaves
git diff > ../patches/0001-google-only-login.patch          # 0001 touches apps/, packages/ and turbo.json
git checkout -- . && cd ..
```

For `0002-dockerfile.patch`, the same with `git diff -- Dockerfile`. Apply the patches in order on
a clean `upstream/` to check, commit them, and push: the build runs again.

## License

Cal.diy is MIT-licensed (`upstream/LICENSE`). The patches and the rest of this repository are offered
under the same terms.

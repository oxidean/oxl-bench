# Bun test setup

Install the pinned SPA dependencies and matching Playwright Chromium once:

```sh
bun install
bunx playwright install chromium
```

`bun run test` runs unit, API integration, Octane render snapshots, and browser
UI/screenshot checks. Browser tests build the SPA and serve the production
assets from an isolated ephemeral server. Refresh browser images with
`UPDATE_SNAPSHOTS=1 bun run test:browser`; refresh render snapshots with
`bun run test:render --update-snapshots`.

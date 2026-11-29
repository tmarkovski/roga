# Site

The landing page at [roga.sh](https://roga.sh). It's static files in `public/` with no build step, served by Cloudflare Workers ([decision 22](../docs/decisions/0022-host-the-landing-page-on-cloudflare-workers.md)).

## Copy

Lead with concrete workflows: reviewing branches, managing worktrees and tracking coding agents in a native Mac app. Use direct headings and short, factual descriptions. Keep the tone practical, with room for a little humor in the house and history replay. Avoid competitor comparisons, sales slogans and exaggerated claims. Link performance numbers to their measurements, label upcoming features, and keep page metadata consistent with the visible copy.

## Running it

This serves the page the way Cloudflare will, with the headers in `public/_headers` and the 404 page:

```bash
npx --yes wrangler@4.157.0 dev --cwd site
```

## Deploying

[`site.yml`](../.github/workflows/site.yml) runs whenever something in `site/` changes. Merging to `main` deploys to roga.sh, and a pull request gets a comment with the address of its preview.

## Analytics

Cloudflare adds its Web Analytics script to the page when a browser asks for it, so the live page isn't quite the file in `public/`, and `curl` gets it without the script. The policy in `public/_headers` allows that script and lets it report to the site itself. Tightening the policy stops the numbers without any visible sign on the page, apart from an error in the browser console.

## Setting it up

This only needs doing once.

1. In the [Cloudflare dashboard](https://dash.cloudflare.com/profile/api-tokens), create an API token from the **Edit Cloudflare Workers** template, limited to your account and the `roga.sh` zone.
2. Add the token and your account ID to the repository. Each command asks for its value, so it stays out of your shell history:

   ```bash
   gh secret set CLOUDFLARE_API_TOKEN --repo tmarkovski/roga
   ```

   ```bash
   gh secret set CLOUDFLARE_ACCOUNT_ID --repo tmarkovski/roga
   ```

3. Merge the site to `main`. The first deploy creates the Worker and attaches `roga.sh` to it. Cloudflare won't make a preview for a Worker that doesn't exist yet, so the **Preview** job on that first pull request fails. Later pull requests get their previews.
4. Previews live on `workers.dev`, so the account needs a subdomain there. The dashboard offers one the first time you open **Workers & Pages**.

Two settings on the `roga.sh` zone can't be set from this repository, and both are in the dashboard:

- **Send `http://` to `https://`:** turn on **SSL/TLS > Edge Certificates > Always Use HTTPS**.
- **Send `www.roga.sh` to `roga.sh`:** add a proxied `AAAA` record for `www` pointing at `100::`, then use the **Redirect from WWW to root** template under **Rules**.

## The heading font

The headings are rounded, like the wordmark. Safari draws them in the Mac's rounded system font. Other browsers can't reach that font, so `public/fonts/` holds Nunito's ExtraBold from Google Fonts, with only the Latin letters, and its license is in `OFL.txt` beside it. Safari doesn't download it. Browsers on a Mac with Apple's developer fonts installed don't either, because they find SF Pro Rounded by name, so checking how Nunito looks means using a Mac without those fonts or taking `"SF Pro Rounded"` out of the list for a moment.

## The images

`favicon.svg` is the mark from [`docs/design/branding`](../docs/design/branding), and the PNGs were rendered from the same artwork. `index.html` holds its own copies of the house and the wordmark, and nothing keeps these in step automatically. The display around the first screenshot is drawn in CSS, and its menu bar and the hill on its wallpaper reuse the header's house through the `house` id, so that id has to stay.

`public/shots/` holds screenshots of a real build of Roga, in light and dark, pointed at made-up repositories so that nobody's real work appears. The agents in them come from real hook events sent to that build. The merge conflict's resolution, the commit message and the fix for a pull go through the real Resolve with Claude, Generate and Fix with Claude, with a stand-in for the `claude` command whose replies were written for the pictures. The pull's refusal is git's own, from a repository broken the way [decision 63](../docs/decisions/0063-ask-an-agent-to-fix-what-git-refused.md) describes. They're WebP files at twice the size they're shown, and they need retaking when the window has changed enough to look out of date. The repository's README shows `window-light.webp` and `window-dark.webp` too, so renaming them means updating it.

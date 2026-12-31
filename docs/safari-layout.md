# Check a site's layout in Safari's engine

Safari works out some sizes in another way than Chrome does, so a page that is right in Chrome can have parts over each other on an iPad. [`safari-layout`](../.github/actions/safari-layout/action.yml) is a composite action. It opens the built site in WebKit, Safari's engine, and fails when a part leaves its place.

## What it does

It takes one page of each type from the site's sitemap: `/about` is a page of its own, `/news/a` and `/news/b` are one type. Each page is opened fresh at 1133x744, 1024x768, 1180x820, 820x1180 and 390x844, and once more at 1180x820 and then turned upright. It fails on:

1. a part wider than its own column;
2. two pictures or cards of the page's flow that lie over each other;
3. a page that scrolls sideways;
4. a page that does not answer, has no styles, or is not finished after 90 seconds.

There is no second try. What is moved on purpose is left out: a part out of the flow, a negative margin, an offset, a transform, two parts given the same place in a grid, and what a parent cuts off. It sends nothing: every request that is not a read is stopped.

## Using it

Put it in a workflow of its own, so that it runs beside the build, and only when something visible changed:

```yaml
name: safari
on:
  pull_request:
    paths: ['src/**', 'public/**', 'package.json', 'package-lock.json', 'next.config.*', '.github/workflows/safari.yml']
permissions:
  contents: read
jobs:
  safari:
    name: web · safari
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      # checkout, setup-node, npm ci and npm run build as in the site's build
      - uses: cuesoftinc/.github/.github/actions/safari-layout@<full commit> # safari-layout
```

Name the action by its full commit. The `v1` tag belongs to the release guard and does not move for this check. The site needs `@playwright/test` or `playwright`. Inputs: `start` (default `npm start`), `url` (default `http://127.0.0.1:3000`) and `pages` (paths, instead of the sitemap).

Every picture is kept with the run for 14 days as `layout-pictures`.

## What it does not see

It is WebKit on Linux, not an iPad: no touch, no on-screen keyboard. It measures boxes, so a fault inside one drawing, or words that run out of their box, can pass. Look at the pictures too.

## Checks

`tests/safari-layout/run.mjs` (run by CI) runs the real check on pages with one planted fault each, on a clean page full of overlaps made on purpose, on a missing page, and on a sitemap. Two of the pages are right in Chrome and wrong in Safari: a fixed shape with a minimum height, and a fixed shape with a margin inside a grid.

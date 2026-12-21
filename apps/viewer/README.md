# The page of the viewer

The page that the `requests_inspector_viewer` command shows: React, TypeScript
and plain CSS, built with Vite. Not published by itself.

`core` is a Dart package with the code that the page shares with the phone
package (cURL, HAR, addresses, GraphQL, rules). `npm run core` compiles it to
`src/generated/core.js`.

It needs Node (see `engines` in `package.json`) and Flutter, which gets the
packages of `core`.

```sh
(cd core && flutter pub get)
npm ci
npm run core          # again after a change in core or requests_inspector_plus
npm test              # types and unit tests
(cd core && flutter test)
npm run test:browser  # in Google Chrome, after dart pub get in packages/requests_inspector_viewer
```

To put the page into the command, run `dart tool/build_page.dart` in
`packages/requests_inspector_viewer`. It also writes the licenses of everything
in the page to `licenses.txt`.

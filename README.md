# requests_inspector

Monorepo for the Flutter API inspector published as
[`requests_inspector_plus`](https://pub.dev/packages/requests_inspector_plus).

| Folder | What it is |
| --- | --- |
| [`packages/requests_inspector_plus`](packages/requests_inspector_plus) | The Flutter package: log, search, mask, stop and share API requests inside your app. |
| [`packages/requests_inspector_viewer`](packages/requests_inspector_viewer) | The `requests_inspector_viewer` command: see the same traffic live on your computer. |
| [`apps/viewer`](apps/viewer) | Source of the page inside the command: React and TypeScript, built with Vite. Not published. |
| [`images`](images) | README images. Published versions link to this folder, so keep the file names. |

Start with the [package README](packages/requests_inspector_plus/README.md).

## Use the package from git

The package is no longer at the root of the repository, so a git dependency
needs `path`:

```yaml
dependencies:
  requests_inspector_plus:
    git:
      url: https://github.com/dwikyhardi/requests_inspector.git
      path: packages/requests_inspector_plus
```

## Credits and license

A fork of [`requests_inspector`](https://github.com/Abdelazeem777/requests_inspector)
by Abdelazeem Kuratem and its contributors. MIT, see [LICENSE](LICENSE).

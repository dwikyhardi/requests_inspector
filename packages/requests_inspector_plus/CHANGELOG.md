## Unreleased

- **Breaking:** `RequestsInspector` is off by default in release builds. Pass `enabled: true` to keep it on there, for example in a build for testers. Debug and profile builds are unchanged.

## 2.0.0

- **Breaking:** `connectivity_plus`, `graphql_flutter` and `cupertino_ui` are no longer dependencies, because the package never used them. An app that imports one of them must add it to its own `pubspec.yaml`.
- **Breaking:** the Android permission `ACCESS_NETWORK_STATE` came from `connectivity_plus`. An app that needs it and does not get it from another package must add it to its own `AndroidManifest.xml`.

## 1.4.0

- The list on the computer gets up to 8,000 characters of the query of a request, not 500, so that search and rules there see all of a usual one.
- The **Dark Mode** switch in the menu of the inspector moves when you tap it.
- The tree view of a GraphQL query highlights matches in the names of its blocks too. While you search, tapping such a name selects text; the arrow folds the block.
- Copied, shared and shown text:
  - A text is copied and shown as it is, without quotes and escapes. JSON in a text is formatted.
  - Form data lists every field and file, also when names repeat.
  - Objects with `toJson` and values such as dates are shown as JSON at every depth. Before, some of them broke the page or were shown as `Instance of`. A response that is only a number or a bool opens too.
  - Copying the title of a GraphQL request without a name gives its address, not an empty text.
  - The tree view tells the text `"[]"` from an empty list, and shows the size of small files.
- The search of the list no longer fails on a response that is not JSON, such as a stream, and no longer finds `null` in requests without a response.
- Search in the request details:
  - A match no longer repeats characters: with a search for `00`, `1000` was shown as `10000`. Matches do not overlap.
  - The page scrolls to a match only when you search or step to one, not each time the app makes a request. A block that holds the match can be folded.
  - The brace of a GraphQL block is highlighted, as it is counted.
  - **Run** counts the matches of the new response.
  - The field keeps its text when you change the tab, and the keyboard opens each time.
- Responses that Dio turns into errors, such as status 404, can be stopped too, in the app and from the computer. With an edited status that your app accepts, it gets a response, otherwise the error with the edited values.
- The response Stopper works in web builds.
- A masker that fails no longer changes the answer for your app. The error is reported, and the request is not listed.
- A request that is sent before `RequestsInspector` is built no longer keeps the inspector off.
- The system back button closes a dialog of the inspector and then the inspector, and no longer a hidden page of your app. This needs `RequestsInspector` above your `MaterialApp` or inside a page.
- A request without an answer (status 0) is red, not green.
- **Run** says why a request can not be sent again, and may finish after you left the page.
- A WebSocket message can be shared.
- One more shake no longer opens the inspector again after you closed it, and a phone without the sensor reports no error.
- The connection to a computer:
  - **Forget this computer** also tells the computer when the phone is not connected. The app says so when the computer can not be reached.
  - An address that ends with `/` keeps its port.
  - Requests the computer already got no longer count as dropped.
  - Connecting again while the computer still answers no longer loses the next requests.
  - A viewer with too many phones is no longer called unreachable.
  - A link of the viewer also works while the **Computer** tab is open. A field you emptied there stays empty.
- Changing and repeating requests from the computer:
  - A hidden value is no longer guessed when several items of a list were changed: they may have changed places. Type the full values, or change one item.
  - Numbers in a JSON text that you did not change are sent as the app wrote them, also when they are very long.
  - Binary data can not be edited. Before, the note in its place, such as `<binary data, 5 bytes>`, could be sent.
  - A request with a method such as `M-SEARCH` can be changed.
  - A redirect rule follows a 303 answer to a request with a body.
  - A rule for a GraphQL document with several operations gets the name of the one that was sent.
  - A large body that is an object with `toJson` is cut, or stays on the phone, like others.
- The status filter of the response Stopper takes only digits. Before, other text turned the filter off and stopped everything.
- Only a body that starts like a GraphQL document counts as GraphQL. Before, a search such as `{"query": "shoes", "page": 2}` was shown without its other fields, and the cURL command of `query=shoes&page=1` sent another body. A field that is called `query` or `subscription` no longer gives the request its name.
- The tree of a GraphQL document leaves comments out, keeps an alias and directives on the line of their field, and reads texts with brackets in the arguments.
- cURL and HAR hold what was sent:
  - A `GraphQLInspectorLink` request has its own headers, with the masked values hidden, and its variables. Before, it had the headers of the response, and the HAR file only the document. Without a `masker`, a cURL or HAR you share holds its `authorization` and `cookie` in clear, as for a Dio request.
  - A GraphQL document that Dio sent as plain text stays plain text. Only one that was added with `addNewRequest` gets the JSON a server needs.
  - Form fields with lists, nested maps or `null` are written as Dio sends them, with any spelling of `Content-Type`. Dio's default for lists is used, also when the request has another `listFormat`. The HAR file has them as form fields, not as JSON.
  - The cURL command names a file such as `3-bytes-body.bin` for a body of bytes, and `body.bin` for a stream. Put the body there first. The HAR file has only a comment for them. Before, bytes were a list of numbers in both.
  - The cURL command leaves out `Content-Length` in any spelling and headers that are `null`, and sends empty headers.
  - The HAR file of one request has the headers of the response, no `postData` without a body, and the name of this package. It no longer fails on values such as dates.
- A `GraphQLInspectorLink` request shows how long it took, no longer 0 ms.
- `SensitiveDataMasker` replaces only the masked values in a text that holds JSON. Long numbers and the format of the rest stay as they were.

## 1.3.0

- **Security:** `SensitiveDataMasker` now also masks form data, objects with `toJson`, and nested names such as `user[password]`. Before, these values were shown in the inspector or sent to the computer in clear, and a redirect rule could pass nested form fields to the other server. The real request is still never changed. A redirect rule refuses an object that becomes plain text, unless the rule allows bodies that can not be checked.
- **Security:** `GraphQLInspectorLink` and `addNewRequest` take an optional `masker`. The one of the Dio interceptor never applied to them, although the README said that the computer gets masked values. Pass it there too.
- `Proxy-Authorization` is masked by default.
- `SensitiveDataMasker.mask` returns a masked copy of `FormData`, no longer the same object.
- The query in the address of a GraphQL link is shown as query parameters, and a redirect rule sends it along.
- The Stopper dialogs send what their fields show. Fields you do not touch keep the exact value of the app.
  - Text that is not valid JSON, headers or query parameters that are not an object, and an empty status show an error at the field and block **Send** or **Receive**. Before, an old value was sent instead, or status 200.
  - An emptied field means none: no body, no headers or no query parameters. The content type of a body can be changed, but not removed.
  - A text body is edited and sent as plain text, without the quotes and escapes of JSON.
  - A body can be added to a request without one. Text that starts with `{` or `[` has to be valid JSON, anything else is sent as plain text. An added body has the content type `application/json`, unless the headers name another one. This also counts for a body added from the computer.
  - Form data is edited as a list of fields, such as `[{"name": "value"}]`, which keeps the order and repeated names. Its files are listed below and sent unchanged. Before, such edits were dropped.
  - `null` stays `null`, and no longer becomes an empty text. Copied and shared text shows `null` too.
  - The dialog also opens for a body that is a number or a bool, or that holds values JSON does not have, such as a date. Bytes and streams are shown, but can not be edited.
  - Typed text stays when you scroll or change the method.
- A stopped response keeps its headers when they were not edited. Before, the app got none.
- Edited GraphQL variables of a request that was paused from the computer are sent.

## 1.2.0

- See the requests of your app live in the browser of a computer, over the local network (Wi-Fi), with the companion command [`requests_inspector_viewer`](https://pub.dev/packages/requests_inspector_viewer). On the computer, run `dart pub global activate requests_inspector_viewer` and then `requests_inspector_viewer`. In the app, open the inspector, choose **Show on a computer** in its menu (⋮), type the address and the code the command shows, and press **Connect**. Nothing is sent before that. The code lets the phone check that it talks to the right computer. It is needed once: after that the phone connects again by itself (after a restart of the app only on Android and iOS). Not available on the web.
- The computer gets what the inspector shows, over an encrypted connection: masked values if you use a `SensitiveDataMasker`, and otherwise the real ones. It can pause, change, fake, redirect, slow down or repeat requests only after you turn on **Control from computer**, for that computer only. Changed requests are marked in the inspector.
- The live viewer does not slow down the app. The phone builds the copy for the computer after the app got its response, or before it when another interceptor comes after the one of the inspector. It sends copies only while a page of the viewer is open, and until then keeps the newest 1,000 requests or about 64 MB. Requests and responses are paused only while a page is open to answer.
- A body larger than 64 KB stays on the phone until somebody opens it on the computer, or saves it as HAR or as a session. Large frames are packed with zlib in a background isolate.
- The connection waits 20 s for the answer to a ping, so a slow network keeps it.
- In debug builds, **Control from computer** stays on after a restart of the app, for the same computer. Turning it off, **Disconnect** and **Forget** clear it. Release and profile builds always start with it off.
- A rule from the computer can be for GraphQL requests without an operation name only, so it does not change the named ones on the same address.
- The cURL command of an upload has only the name of the file, not its path on the phone, and no longer the content type with a wrong boundary. Run it in the folder that holds the file.
- Copied text has no control characters, only tabs and line breaks. A cURL command writes them as escapes, so that it still sends the same.
- New setting `liveViewer` on `RequestsInspector` and `InspectorController`. It is on by default, except in release builds, and works only while `enabled` is true.
- New API: `InspectorController().liveViewer` is a `LiveViewer` (a `ChangeNotifier`) with `connect`, `connectWithLink`, `reconnect`, `disconnect`, `forget`, `status` and `allowsControl`. Errors come as `LiveViewerException`. `InspectorController().showLiveViewer(link: ...)` opens the connect screen, for example with a `requests-inspector:` link from the QR code of the command.
- The package moved to `packages/requests_inspector_plus` in its repository. Its API did not change. To depend on the git repository, add `path: packages/requests_inspector_plus`.
- The Android setup of the example works with Flutter 3.50: Gradle 9.5.0, Android Gradle plugin 9.3.1, Kotlin 2.4.20 and Java 17.
- New dependency `crypto`. `http` now needs `^1.0.0`.

## 1.1.0

- Add GitHub Actions CI, automatic version tagging after successful CI on `main`, and OIDC publishing to pub.dev.
- Migrate inspector UI, exported stopper dialogs and example to `material_ui` ^1.11.1 with `cupertino_ui` ^1.1.7 (Flutter >=3.47.0, Dart >=3.13.0). Modern host apps no longer need `MaterialUiCompatibilityBridge` for stopper dialogs; model and stopper callback APIs are unchanged.

## 1.0.1

- Update package metadata.

## 1.0.0

- Renamed and published as `requests_inspector_plus`, a fork of [`requests_inspector`](https://github.com/Abdelazeem777/requests_inspector) by Abdelazeem Kuratem (MIT). Update your imports to `package:requests_inspector_plus/requests_inspector_plus.dart`.
- Includes runtime capture gating (`isEnabled`), sensitive-data masking (`SensitiveDataMasker`) and GraphQL operation labelling on top of the original feature set.

> The history below is inherited from the upstream `requests_inspector` package.

## 5.5.0

- `RequestsInspectorInterceptor` now supports masking sensitive information via the new `SensitiveDataMasker` (redacts secrets like tokens, passwords and cookies from the logged headers, query params, request/response bodies and GraphQL variables — the real request/response are never altered).
- `RequestsInspectorInterceptor` gains an optional `isEnabled` `ValueListenable<bool>` to toggle capture on/off at runtime (capture is always on when omitted).
- `RequestsInspectorInterceptor` now labels GraphQL POSTs by their `operationName` and surfaces their variables (parity with `GraphQLInspectorLink`).

## 5.4.0

- Add Search feature on the request details page.

Special thanks to [amirbahrawy](https://github.com/amirbahrawy) and [Nourhan Sabrii](https://github.com/NourSabry) for this amazing contribution! 🎉

## 5.3.0

- New Search and Filters for Requests List.
- Add filters for Request and Response Stopper.

Special thanks to [Hamid Montazeri](https://github.com/hamidhandid) for this amazing contribution that makes the inspector much more powerful and user-friendly! 🎉

- Add Expand/Collapse json objects switch button for the JSON Tree View.

Special thanks to [MohamedGawdat](https://github.com/MohamedGawdat) for this amazing contribution! 🎉

## 5.2.2

- Fix Selectable text at normal view (#55), thanks to [Nourhan Sabrii](https://github.com/NourSabry).
- Upgrade `share_plus` to `^12.0.1` to fix iOS crash when `sharePositionOrigin` is missing.

## 5.2.1

- Enhance json pretty converter `convert` method to handle additional data types including bool, num, and null.
- Update README.md file with the new HAR file support.

## 5.2.0

- Add support for sharing HAR files.

## 5.1.1

- Add `defaultTreeViewEnabled` parameter to `RequestsInspector` widget to control the initial state of the JSON tree view.

```dart
RequestsInspector(
  defaultTreeViewEnabled: false,
  child: MyApp(),
);
```

## 5.1.0

- **FormData Inspection Support**: Now you can inspect FormData requests with proper formatting and display, thanks to [Mostafa Alazhariy](https://github.com/MAlazhariy).
- **Cloudflare Protection Fix**: Bypass Cloudflare protection errors in example app by adding browser-like headers, thanks to [mostafaelzahry](https://github.com/mostafaelzahry).
- **Fix Context Menu Issue**: Added custom `contextMenuBuilder` to all `SelectableText` widgets to prevent context menu conflicts and improve text selection behavior, thanks to [Nourhan Sabrii](https://github.com/NourSabry).
- **Upgrade Dependencies**: Upgraded `gql` package to latest stable version `1.0.0`.
- **Code Quality Improvements**: Major code refactoring with clean up formatting and improved readability across multiple files.

## 5.0.3

- Add status code and headers input fields in `Responses Stopper` Dialog.

## 5.0.2

- Set `initiallyExpanded` to `true` by default.

## 5.0.1

- Update dependencies, thanks to [ahmedsabahi](https://github.com/ahmedsabahi).

## 5.0.0

- 🌗 **Dark/Light Mode Toggle**: Automatically adapts to system theme or user preference with manual toggle option.
- 📋 **Click to Copy Content**: Makes it easier to copy values such as headers, URLs, and JSON content with a single tap.
- 📂 **Expandable/Collapsible Sections**: Improves navigation by letting users toggle visibility of large sections like headers, request/response bodies, etc.
- 🌳 **JSON Tree View**: Added JSON-Tree display option with a structured, interactive tree view — expandable and more readable.
- 🎨 **UI/UX Refinements**: Added spacing, border radius, section highlights, and consistent padding for better layout and readability in both light and dark modes.
- Major code refactoring with better separation of concerns and improved widget structure.
- Enhanced user experience with modern, clean interface design.

Special thanks to [BelalNayzak](https://github.com/BelalNayzak) for this amazing contribution that makes the inspector much more powerful and user-friendly! 🎉

## 4.2.3

- Add `ShareType` enum to choose the type of the share content and `Both` option to share both `cURL` and `Normal Log`.

## 4.2.2

- When there is data from error, show error first [#44](https://github.com/Abdelazeem777/requests_inspector/pull/44), thanks to [AnthonyXcode](https://github.com/AnthonyXcode)

## 4.2.1

- Fix `connectivity_plus` version dependency issue with `graphql` thanks to [MohamedGawdat](https://github.com/MohamedGawdat)

## 4.2.0

- Support Flutter v3.27.0 thanks to [MAlazhariy](https://github.com/MAlazhariy)

## 4.1.2

- Dispose singleton when dispose notifier thanks to [AnthonyXcode](https://github.com/AnthonyXcode).

## 4.1.1

- Downgrade `connectivity_plus` to the most suitable version.

## 4.1.0

- Start depending on `sensor_plus` instead of using `shake` package to handle the shaking event.
- Start using flutter v3.19.6.
- Increase the version to `4.1.0` because the `4.0.4` version is a sign of trouble 😅.

## 4.0.4

- Add a stunning and captivating new logo, thanks to the incredibly talented [Yumna Hossam](https://www.behance.net/yumnahossam). 🎉️🎉️
- Update documentation (`README.md`) file.

## 4.0.3

- Update documentation (`README.md`) file.

## 4.0.2

- Revert the latest solution provided on v4.0.1 because of related issue with `flutter_zoom_drawer` package.

## 4.0.1

- Update README.md file.
- Reverse between the `child` widget and the `Inspector` widget on the internal PageView to start with `Inspector` first.

## 4.0.0

- Completely new UI theme for the inspector. 🎉️🎉️
- Enhance user experience and texts readability. 😃

## 3.5.0

- Add the ability to intercept the response before sending it to the client and modify it. 🥳
- Renamed the Request intercept and Response intercept to `Stopper` so now both come under `Request Stopper` and `Response Stopper` respectively .

## 3.4.1

- Update showInspectorOn enum value from Shaking to Both.

## 3.4.0

- Add the ability to intercept the request before sending it to the server and modify it.

## 3.3.2

- Add request Duration to the request details for HTTP and GraphQL.

## 3.3.1

- Add support for Flutter v3.16.\*, thanks to [the-best-is-best](https://github.com/the-best-is-best).
- Upgrade `gql` package to v1.0.0+1.

## 3.3.0

- Increase the shaking count to 3 times to open the inspector.
- Remove HasuraGraphQL support for now because of the packages conflicts.

## 3.2.1

- Fix `hideInspectorBanner: true` no longer crashes the app, thanks to [vlytvyne](https://github.com/vlytvyne).

- Fix `ShowInspectorOn.LongPress` not working if `ShowInspectorOn.Shaking` is set, thanks to [vlytvyne](https://github.com/vlytvyne).

- Update README.md file.

## 3.2.0

- Now you can share your request as a `cURL` command. 🥳
  <br>

  **Note:**
  You can use `cURL` command to send the request again from your terminal.
  _OR_
  You can import the command to [Postman](https://www.postman.com/) to send the request again for more flexibility and control on the debugging process. 💪💪

## 3.1.2

- Upgrade `share_plus` v7.0.2.

## 3.1.1

- Refactoring the `example` project for better understanding thanks to [Moaz El-sawaf](https://github.com/moazelsawaf).
- Support flutter latest version v3.10.6.

## 3.1.0

- `WebSocketLink` is supported using the normal `GraphQLInspectorLink`.

## 3.0.1

- Fix share request bug with the iPad.

## 3.0.0

- Presenting `GraphQLInspectorLink` for supporting `GraphQL` clients. 🎉️
  (Thanks to [Abdelrahman Tareq](https://github.com/AbdoTareq) PR ).

- Some Refactoring for `HasuraGraphQL` support.

## 2.5.0

- Support `HasuraGraphQL`.

## 2.4.0

- Support `Dio` v5.

## 2.3.5

- Reformat shared text to be more readable.

## 2.3.4

- Support `Flutter 3`.
- Update `Share_plus` version.

## 2.3.3

- Extract built-in params from the url using `RequestsInspectorInterceptor`.

## 2.3.2

- Fix run again bug with `RequestsInspectorInterceptor` while using `baseUrl`.

## 2.3.1

- Fix json converter bug with FormData on share bug.

## 2.3.0

- Add share button to share request content.
- Add unique black border to the selected requests.

## 2.2.1

- Fix Nested `MaterialApp` bug with `Navigator` and `BuildContext`.
- Some UI enhancement.

## 2.2.0

- Add `Run again` button to rerun the `selectedRequested` from the package itself.
- Add `Clear all` button to remove all `RequestsDetails` from requests list.

## 2.1.2

- UI enhancement.

## 2.1.1

- Fix `UNIDENTIFIED` error.

## 2.1.0

- New UI theme is implemented.

## 2.0.2

- Fix `requestBody` not showing when using `RequestsInspectorInterceptor` bug.

## 2.0.1

- Fix supported platforms problem.

## 2.0.0

- Add support for Web, MacOs, Windows and Linux.
- More screenshots for the other platforms.
- `sentTime` now is optional and the default value is `DateTime.now()`.
- Add better explanation for usage of `ShowInspectorOn{LongPress, Shaking, Both}` enum with `RequestInspector` widget.

## 1.2.2

- Enhance time text appearance on SelectedRequest tab.
- Fix selecting the current selected request not moving the SelectedRequest Tab bug.

## 1.2.1

- Fix bug with `RequestInspectorInterceptor` to handle request onError.

## 1.2.0

- Add support for `queryParameters` if not send inside the `url`.

```dart
final params = {'userId': 1};

InspectorController().addNewRequest(
    RequestDetails(
      ...
      queryParameters: params,
      ...
```

## 1.1.3+7

- Add `RequestsInspectorInterceptor` that can be used with `Dio` instead of using normal `InspectorController.addRequest` method.

## 1.0.3+6

- Add an option for opening inspector by passing `showInspectorOn` to `RequestsInspector` widget.

**by default it is `Shaking`.**

```dart
enum ShowInspectorOn {
  LongPress,
  Shaking,
  Both,
}
```

## 1.0.2+5

- Reset `MaterialApp` widget back because of select text feature was not working correctly.

## 1.0.1+4

- Remove `Navigator` from the `Inspector` widget tree.

## 1.0.0+3

- Make sure the shaking sensor closed on dispose.
- Move package to stable version `v1.0.0+3`.

## 0.0.2+2

- Rename `RequestsInspectorController` to `InspectorController` to solve naming confusion.
- Add full example on `README.md` file.

## 0.0.1+1

- Fix screenshots on `README.md` file.

## 0.0.1

- Initial release.

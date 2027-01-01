[![Stand With Palestine](https://raw.githubusercontent.com/TheBSD/StandWithPalestine/main/banner-no-action.svg)](https://thebsd.github.io/StandWithPalestine)

<div align="center" bgcolor="white">
<img src="https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/logo_with_text_right.png" height= "350">
</div>

# requests_inspector_plus 🕵

[![pub package](https://img.shields.io/pub/v/requests_inspector_plus.svg)](https://pub.dev/packages/requests_inspector_plus)

A Flutter package for **logging** API requests (**Http Requests** & **GraphQL**) requests.

> `requests_inspector_plus` is a fork of [`requests_inspector`](https://github.com/Abdelazeem777/requests_inspector) by Abdelazeem Kuratem, extended with runtime capture gating, sensitive-data masking and GraphQL operation labelling.

### Main Features:

1.  Log your `Http request`, `GraphQL` and `WebSockets`.
2.  Intercept your requests and responses for testing.
3.  Share request details as json, `cURL`, or `HAR` file to re-run it again (ex. `Postman`).
4.  [See the requests live on your computer](#see-the-requests-on-your-computer), from one or more phones.

And more and more

##### To get the `RequestsInspector` widget on your screen:

1.  📱💃 : **Shake** your phone.

2.  📱👈 : **Long-Press** on any free space on the screen.

<img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/mobile_list.jpg" width ="280" /> <img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/mobile_request.jpg" width ="280" />

Also you can share the request details as (**Log**, **cURL** command, or **HAR** file) with your team to help them debug the API requests.

**From Inspector to Postman 🧡 🎉️**
Now you can extract `cURL` command from the **inspector** to send the request again from your terminal or [Postman](https://www.postman.com/) 💪💪

<img src="https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/curl_share_request.gif" width="600"/>

**HAR File Support 📦 🎉️**
You can now share requests as **HAR (HTTP Archive)** files! HAR files are a standard format that can be imported into various tools like [Postman](https://www.postman.com/), [Proxyman](https://proxyman.com/), or any HAR-compatible tool for debugging and analysis. You can share HAR files in two formats:

- **HAR text**: Copy the HAR content as text
- **HAR file (.har)**: Share as a downloadable `.har` file

The HAR format includes complete request/response details, headers, timing information, and more, making it perfect for comprehensive API debugging and sharing with your team.

---

## `Setup`

Requires Flutter >=3.47.0 and Dart >=3.13.0. The inspector's own app and
exported stopper dialogs use modern Material UI types. See the changelog for
the import migration. They work under a modern `MaterialApp` without a
compatibility bridge. No theme types are re-exported. Request/response models,
stopper callbacks and the host `GlobalKey<NavigatorState>` API are unchanged.

For localized hosts, configure `GlobalMaterialLocalizations.delegates` together
with your `supportedLocales`. Stopper routes use the
host's localizations and navigator while keeping the inspector's selected
light/dark theme and left-to-right editor layout. The inspector's own app
continues to use its independent theme and default English localizations.

To test local changes before publication, override the app's dependency:

```yaml
dependency_overrides:
  requests_inspector_plus:
    path: ../requests_inspector/packages/requests_inspector_plus
```

To depend on the git repository, add `path`: the package is not at the root of
the repository.

```yaml
dependencies:
  requests_inspector_plus:
    git:
      url: https://github.com/dwikyhardi/requests_inspector.git
      path: packages/requests_inspector_plus
```

First, add it at the top of your `MaterialApp`.

```dart
void main() {
  runApp(const RequestsInspector(
    child: MyApp(),
  ));
}
```

The inspector is on in debug and profile builds, and off in release builds. Pass
`enabled` to decide yourself, for example for a
[release build for testers](#in-a-release-build-for-testers).

### 1\. RESTful API:

#### Using `Dio`, pass by `RequestsInspectorInterceptor()` to `Dio.interceptors` and we are good to go 🎉️🎉️.

```dart
final dio = Dio()..interceptors.add(RequestsInspectorInterceptor());
```

#### Masking sensitive information

Pass a `SensitiveDataMasker` to redact secret values (tokens, passwords,
cookies, ...) from the headers, query parameters, request body, GraphQL
variables and response body **before** they are stored for display. Masking is
applied only to the logged copy — the real outgoing request and the live
response are never altered.

```dart
final dio = Dio()
  ..interceptors.add(
    RequestsInspectorInterceptor(
      // Uses SensitiveDataMasker.defaultMaskedKeys when `maskedKeys` is omitted.
      masker: SensitiveDataMasker(
        maskedKeys: {'authorization', 'password', 'staticToken'},
        placeholder: '***',
        // Optional: customize the masked value per key.
        // maskValueBuilder: (key, value) => '<redacted $key>',
      ),
    ),
  );
```

Matching is by **key name**, case-insensitively, and works recursively through
nested maps/lists, form data, objects with `toJson` and even JSON encoded inside
string values. A nested name such as `user[password]` matches `password`. A value
without a key of its own is not found, such as one written directly into a GraphQL
document, a form-encoded text body, or a part of an address other than its query.

The masker belongs to one interceptor. Give the same one to every other place that
adds requests, or they are shown with their real values:

```dart
final masker = SensitiveDataMasker();

Dio()..interceptors.add(RequestsInspectorInterceptor(masker: masker));
GraphQLInspectorLink(HttpLink(url), masker: masker);
InspectorController().addNewRequest(requestDetails, masker: masker);
```

#### Toggling capture at runtime

Pass an `isEnabled` `ValueListenable<bool>` (e.g. a `ValueNotifier`) to turn
capture on/off at runtime — while it is `false` nothing is recorded and the
request/response stoppers are skipped. When omitted, capture is always on.

```dart
final networkLogEnabled = ValueNotifier<bool>(false);
final dio = Dio()
  ..interceptors.add(
    RequestsInspectorInterceptor(isEnabled: networkLogEnabled),
  );

// later, from a developer-options switch:
networkLogEnabled.value = true;
```

### If you don't use `Dio` then don't worry

In your API request just add a new `RequestDetails` using `InspectorController` filled with the API data.

```dart
InspectorController().addNewRequest(
    RequestDetails(
        requestName: requestName,
        requestMethod: RequestMethod.GET,
        url: apiUrl,
        queryParameters: params,
        statusCode: responseStatusCode,
        responseBody: responseData,
        ),
    );
```

### Real Restful example

a. Normal `InspectorController().addNewRequest`.

```dart
Future<List<Post>> fetchPosts() async {
  final dio = Dio();
  final params = {'userId': 1};

  final response = await dio.get(
    'https://jsonplaceholder.typicode.com/posts',
    queryParameters: params,
  );

  final postsMap = response.data as List;
  final posts = postsMap.map((postMap) => Post.fromMap(postMap)).toList();

  InspectorController().addNewRequest(
    RequestDetails(
      requestName: 'Posts',
      requestMethod: RequestMethod.GET,
      url: 'https://jsonplaceholder.typicode.com/posts',
      queryParameters: params,
      statusCode: response.statusCode ?? 0,
      responseBody: response.data,
    ),
  );

  return posts;
}
```

b. Using `RequestsInspectorInterceptor`.

```dart
Future<List<Post>> fetchPosts() async {
  final dio = Dio()..interceptors.add(RequestsInspectorInterceptor());
  final response = await dio.get('https://jsonplaceholder.typicode.com/posts');

  final postsMap = response.data as List;
  final posts = postsMap.map((postMap) => Post.fromMap(postMap)).toList();

  return posts;
}
```

### Finaly, `Shake` your phone to get the `Inspector`

<img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/mobile_list.jpg" width ="280" /> <img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/mobile_request.jpg" width ="280" />

---

### 2\. GraphQl:

To use `requests_inspector_plus` with [graphql_flutter](https://pub.dev/packages/graphql_flutter) library.
you jus need to wrap your normal `HttpLink` with our `GraphQLInspectorLink` and we are done.

Add `graphql_flutter` (or `graphql`) to the `pubspec.yaml` of your app. This package does not bring in `graphql_flutter`.

**Example:**

```dart
Future<List<Post>> fetchPostsGraphQlUsingGraphQLFlutterInterceptor() async {
  final client = GraphQLClient(
    cache: GraphQLCache(),
    link: Link.split(
      (request) => request.isSubscription,
      GraphQLInspectorLink(WebSocketLink('ws://graphqlzero.almansi.me/api')),
      GraphQLInspectorLink(HttpLink('https://graphqlzero.almansi.me/api')),
    ),
  );
  const query = r'''query {
    post(id: 1) {
      id
      title
      body
    }
    }''';

  final options = QueryOptions(document: gql(query));
  final result = await client.query(options);
  if (result.hasException) {
    log(result.exception.toString());
    return [];
  }
  log(result.data.toString());
  var post = Post.fromMap(result.data?['post']);
  return [post];
}
```

---

### Stopper (Requests & Responses)

`requests_inspector_plus` **(Stopper)** enables your to stop and edit requests (before sending it to server) and responses (before receiving it inside the app).

- First, you need to add navigatorKey to your `MaterialApp` then pass it to `RequestsInspector` to show Stopper dialogs.

<!-- end list -->

```dart
final navigatorKey = GlobalKey<NavigatorState>();

void main() => runApp(
  RequestsInspector(
    // Add your `navigatorKey` to enable `Stopper` feature
    navigatorKey: navigatorKey,
    child: const MyApp(),
  ),
);

// ...

@override
Widget build(BuildContext context) {
  return MaterialApp(
    navigatorKey: navigatorKey, // <== Here!
    // ...
```

- Second, just enable it from Inspector and it will stop the requests and responses of every `Dio` that has the `RequestsInspectorInterceptor`. Requests of the `GraphQLInspectorLink`, and those you add with `addNewRequest`, are never stopped.

A dialog sends what its fields show: an emptied field means none, and fields you do not touch keep the exact value of your app. Text that can not be read, such as invalid JSON, shows an error and is not sent. Form data is edited as a list, `[{"name": "value"}]`; its files are sent unchanged.

<img src="https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/stopper_feature.gif" width="280"/>

---

### See the requests on your computer

[`requests_inspector_viewer`](https://pub.dev/packages/requests_inspector_viewer)
shows the requests of your app in the browser of your computer while they happen,
for one or more phones at once. You can search them, copy them as cURL, save them
as HAR, compare them, pause and change them, and send them again. You can also
fake responses, send requests to another server and make the network look slow.

```sh
dart pub global activate requests_inspector_viewer
requests_inspector_viewer
```

In the app, open the inspector, choose **Show on a computer** in its menu (⋮),
type the address and the code the command shows, and press **Connect**. Nothing is
sent before that. While a computer is connected, the app shows a small label. Drag
it out of the way or hide it with ×. Tap it for the **Computer** tab, where you can
disconnect. A hidden label comes back with the next connection, and while the
computer changes requests.

The code is needed once. After that the phone connects by itself when the app or
the command starts again. After **Disconnect** it waits until you press
**Reconnect**. **Edit** changes the address of the computer and the name of the
phone, and **Forget this computer** ends it for good. When the computer can not be
reached then, the app says so: choose **Forget** for the phone on its page too.

The computer gets what the inspector shows, and for a GraphQL request also its
headers, over an encrypted connection. Values are masked for requests whose
interceptor, `GraphQLInspectorLink` or `addNewRequest` has a
[`SensitiveDataMasker`](#masking-sensitive-information), and real otherwise. The phone
sends requests only while the viewer is open in a browser on the computer. Until
then it keeps the newest 1,000 requests, or about 64 MB of them, and sends them
when a page opens. A body larger than 64 KB stays on the phone until somebody
opens it on the computer. The computer can only pause, change, fake, redirect, slow down
or repeat requests after you turn on **Control from computer**, for that computer
only. While the computer changes requests, the app says so at the bottom of the
screen with a button to turn all of it off, and every changed request is marked in
the inspector.

This works for requests that pass through `RequestsInspectorInterceptor` or
`GraphQLInspectorLink`:

- A request added with `addNewRequest` can only be viewed, and so can a WebSocket
  message.
- Pausing works for the Dio interceptor, not for the GraphQL link.
- While `isEnabled` of the interceptor is `false`, the interceptor does nothing.
  The computer can not change those requests either, so they go to the real server.
- Put the interceptor after the ones that change a request, such as the one that
  adds your token. For a request that is faked or redirected, Dio skips the
  `onRequest` of the interceptors behind it.
- A redirected request uses a connection of its own, without the proxy and the
  certificate settings of your `Dio`.

#### In a release build for testers

The inspector and the viewer are off in release builds. Turn them on yourself for
a build that only testers get:

```dart
RequestsInspector(
  // For example from `flutter build apk --dart-define=QA=true`.
  enabled: kDebugMode || const bool.fromEnvironment('QA'),
  liveViewer: kDebugMode || const bool.fromEnvironment('QA'),
  child: const MyApp(),
)
```

Do not do this in the version for your users: anyone holding the phone could then
read its traffic.

#### From code

```dart
final viewer = InspectorController().liveViewer;
try {
  await viewer.connect(address: '192.168.1.5:9394', code: 'XXXX-XXXX-…');
} on LiveViewerException catch (error) {
  print(error.message);
}
// viewer.status, viewer.allowsControl = true
// viewer.disconnect(), viewer.reconnect(), viewer.forget()
```

`LiveViewer` is a `ChangeNotifier`, so you can listen to it.

#### With the QR code

The QR code holds a link that starts with `requests-inspector:`. Register that
scheme, and scanning the code with the camera of the phone opens your app on the
connect screen with everything filled in. The person still has to press
**Connect**.

<details>
<summary>Android, in <code>AndroidManifest.xml</code> inside the main activity</summary>

```xml
<intent-filter>
    <action android:name="android.intent.action.VIEW"/>
    <category android:name="android.intent.category.DEFAULT"/>
    <category android:name="android.intent.category.BROWSABLE"/>
    <data android:scheme="requests-inspector"/>
</intent-filter>
```

</details>

<details>
<summary>iOS, in <code>Info.plist</code></summary>

```xml
<key>CFBundleURLTypes</key>
<array>
    <dict>
        <key>CFBundleURLSchemes</key>
        <array>
            <string>requests-inspector</string>
        </array>
    </dict>
</array>
```

</details>

If your app handles links with a plugin or turned off Flutter's deep linking, pass
the link on yourself: `InspectorController().showLiveViewer(link: link)`. Do not
give a link from outside to `connectWithLink`, because that connects without
asking.

#### What each platform needs

| Platform | What to do |
| --- | --- |
| Android | Release builds need `<uses-permission android:name="android.permission.INTERNET"/>` in `src/main/AndroidManifest.xml`. An app that targets Android 17 (API level 37) also needs `ACCESS_LOCAL_NETWORK`, which the person must allow. |
| Android emulator | Use the address `10.0.2.2:9394`. |
| iPhone and iPad | Add `NSLocalNetworkUsageDescription` to `Info.plist` with the reason. iOS asks the person on the first connection. If they refused, they can change it in Settings, Privacy & Security, Local Network. |
| iOS simulator | Use the address `127.0.0.1:9394`. |
| macOS | Add `com.apple.security.network.client` to both entitlements files. |
| Windows, Linux | Nothing. |
| Web | Not supported: a browser does not let the app check that it talks to the right computer. |

Only Android and iOS apps remember the computer after a restart of the app, in
their folder for caches. When the system clears that folder, the phone needs a code
again. In release and profile builds, **Control from computer** is off again after
every restart of the app. Debug builds remember it together with the computer, so it
stays on through hot restarts and restarts of the app until you turn it off,
disconnect or forget the computer. Pausing and the changes made on the computer are
never remembered. Control also goes off when the command restarts while the app
runs.

The [README of the viewer](https://pub.dev/packages/requests_inspector_viewer)
describes the page, its limits and how the connection is protected.

---

### For Web, Windows, MacOS and Linux

Obviously, The shaking won't be good enough for those platforms 😅

So you can specify `showInspectorOn` with `ShowInspectorOn.LongPress`.

```dart
void main() {
  runApp(const RequestsInspector(
    showInspectorOn: ShowInspectorOn.LongPress,
    child: MyApp(),
  ));
}
```

OR, you can just pass `ShowInspectorOn.Both` to open the `Inspector` with `Shaking` or with `LongPress`.

```dart
void main() {
  runApp(const RequestsInspector(
    showInspectorOn: ShowInspectorOn.Both,
    child: MyApp(),
  ));
}
```

---

## Some images

<img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/web_list.png" width ="280" /> <img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/web_request.png" width ="280" />
<img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/mac_list.png" width ="280" /> <img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/mac_request.png" width ="280" />
<img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/linux_list.png" width ="280" /> <img src = "https://raw.githubusercontent.com/dwikyhardi/requests_inspector/main/images/linux_request.png" width ="280" />

## 🤝 Contributors

Contributors helping improve `requests_inspector_plus`: 💻🎨📖🚧

<table>
  <tr>
    <td align="center">
      <a href="https://github.com/Abdelazeem777">
        <img src="https://avatars.githubusercontent.com/u/30933932?v=4?s=100" width="70px" /><br />
        <sub><b>Abdelazeem</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/BelalNayzak">
        <img src="https://avatars.githubusercontent.com/u/50274195?v=4?s=100" width="70px" /><br />
        <sub><b>Belal</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/MAlazhariy">
        <img src="https://avatars.githubusercontent.com/u/87443208?v=4?s=100" width="70px" /><br />
        <sub><b>Mostafa</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/AbdoTareq">
        <img src="https://avatars.githubusercontent.com/u/29352955?v=4?s=100" width="70px" /><br />
        <sub><b>Abdelrahman</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/Anthony-Chan-Synpulse">
        <img src="https://avatars.githubusercontent.com/u/122436156?v=4?s=100" width="70px" /><br />
        <sub><b>Anthony</b></sub>
      </a>
    </td>
  </tr>
  <tr>
    <td align="center">
      <a href="https://github.com/dev-hussein">
        <img src="https://avatars.githubusercontent.com/u/6766413?v=4?s=100" width="70px" /><br />
        <sub><b>M Hussein</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/vlytvyne">
        <img src="https://avatars.githubusercontent.com/u/44924680?v=4?s=100" width="70px" /><br />
        <sub><b>Vadym</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/MohamedGawdat">
        <img src="https://avatars.githubusercontent.com/u/10387795?v=4?s=100" width="70px" /><br />
        <sub><b>M Gawdat</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/bonaparta13">
        <img src="https://avatars.githubusercontent.com/u/67749770?v=4?s=100" width="70px" /><br />
        <sub><b>Anas</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/moazelsawaf">
        <img src="https://avatars.githubusercontent.com/u/43591891?v=4?s=100" width="70px" /><br />
        <sub><b>Moaz</b></sub>
      </a>
    </td>
  </tr>
  <tr>
    <td align="center">
      <a href="https://github.com/the-best-is-best">
        <img src="https://avatars.githubusercontent.com/u/72160249?v=4?s=100" width="70px" /><br />
        <sub><b>Michelle</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/Abdullah-Mohammed-Ali">
        <img src="https://avatars.githubusercontent.com/u/32640450?v=4?s=100" width="70px" /><br />
        <sub><b>Abdullah</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/ahmedsabahi">
        <img src="https://avatars.githubusercontent.com/u/41107620?v=4?s=100" width="70px" /><br />
        <sub><b>Ahmed</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/NourSabry">
        <img src="https://avatars.githubusercontent.com/u/77892673?v=4?s=100" width="70px" /><br />
        <sub><b>Nourhan</b></sub>
      </a>
    </td>
    <td align="center">
      <a href="https://github.com/AnthonyXcode">
        <img src="https://avatars.githubusercontent.com/u/16952651?v=4?s=100" width="70px" /><br />
        <sub><b>Anthony</b></sub>
      </a>
    </td>
  </tr>
  <tr>
    <td align="center">
      <a href="https://github.com/dwikyhardi">
        <img src="https://avatars.githubusercontent.com/u/29680162?v=4?s=100" width="70px" /><br />
        <sub><b>Dwiky</b></sub>
      </a>
    </td>
  </tr>
</table>

### How to Contribute

We welcome contributions from everyone\! Here's how you can help:

1.  **Report Issues**: Found a bug or have a feature request? [Open an issue](https://github.com/dwikyhardi/requests_inspector/issues)
2.  **Submit Pull Requests**: Have a fix or improvement? We'd love to review your PR\!
3.  **Improve Documentation**: Help us make the docs clearer and more comprehensive
4.  **Share Feedback**: Let us know how you're using the package and what could be better

To add yourself as a contributor, simply follow the contribution guidelines and your efforts will be recognized here\!

---

## Releasing

GitHub Actions runs CI on pull requests and pushes to `main`, followed by
automatic version tagging and OIDC publishing to
pub.dev. CI tests the library, example and release script with Flutter 3.50.0.
Analyzer errors and warnings fail CI. Info notices are allowed in the library only,
not in the example, the viewer or its core.

One-time setup:

1. Add the repository secret `RELEASE_PAT`, using a token that can push tags to
   `dwikyhardi/requests_inspector` (Contents: read/write). A tag pushed with the
   default `GITHUB_TOKEN` cannot trigger the publishing workflow.
2. In the pub.dev package's automated publishing settings, authorize the GitHub
   repository `dwikyhardi/requests_inspector` with tag pattern
   `requests_inspector_plus-v{{version}}`. The publishing workflow is
   `.github/workflows/publish.yml`; no pub.dev token secret is needed.

To release, update `version` in `packages/requests_inspector_plus/pubspec.yaml`
and add its changelog entry, then
merge to `main`. After CI succeeds, **Auto Tag Release** skips already published
versions, validates an unpublished version with `flutter pub publish --dry-run`,
and pushes `requests_inspector_plus-v<version>`. **Publish to pub.dev**
checks that the tag matches the pubspec and belongs to `main`, then publishes via
the official Dart reusable workflow with OIDC.

To retry tagging after fixing setup, manually run **Auto Tag Release** on `main`
after CI has passed. If the tag already exists, rerun its failed publishing job
instead; existing tags are never moved.

## Future plans:

- [x] Add support for `GraphQL`.
- [x] Enhance the `GraphQL` request and response displaying structure.
- [x] Improve the request tab UI and add expand/collapse for each data block.
- [x] Better UI.
- [x] Support Dark/Light Modes.
- [x] Powerful JSON Tree View.
- [x] Collapsable separated sections.
- [x] Click to Copy Content of each section.
- [x] 'WillPopScope' is deprecated and shouldn't be used. Use PopScope instead. The Android predictive back feature will not work with WillPopScope.
- [x] Add search inside the request details page.
- [ ] Add Http Interceptor.

---

## 📃 License

This project is licensed under the MIT License - see the [LICENSE](https://github.com/dwikyhardi/requests_inspector/blob/main/packages/requests_inspector_plus/LICENSE) file for details.

## 🎉 Thank you for using Requests Inspector!

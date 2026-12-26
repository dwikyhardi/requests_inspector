# requests_inspector_viewer

See the API requests of your Flutter app on your computer while they happen.

Your app uses [`requests_inspector_plus`](https://pub.dev/packages/requests_inspector_plus)
to capture its requests. This command receives them over your local network and
shows them in your browser. Nothing goes through the internet: there is no
account, no cloud service and no analytics.

## Start

```sh
dart pub global activate requests_inspector_viewer
requests_inspector_viewer
```

The browser opens, and the terminal shows an address, a code and a QR code.
The command needs only Dart: the page is a plain web page that comes with it.

In the app, open the inspector, choose **Show on a computer** in its menu (⋮), type
the address and the code, and press **Connect**. New requests now appear on the
page. Several phones can connect at the same time,
each with the code that is shown then.

A phone needs the code once. Later it connects by itself when both run, or with
**Reconnect** after you disconnected. When your computer has another address now,
or to rename the phone, choose **Edit** in the app. **Connect a phone** on the page
lists the phones that need no code, each with **Forget**.

The app needs `requests_inspector_plus` 1.2.0 or later. Its
[README](https://pub.dev/packages/requests_inspector_plus#see-the-requests-on-your-computer)
says what each platform needs, how to connect from code and how to offer the
viewer in a release build for testers.

| Option | What it does |
| --- | --- |
| `--port` | Port for phones. 9394, or a free one when that is in use. |
| `--page-port` | Port for the page. 9395, or a free one when that is in use. |
| `--address` | Address to show in the QR code, when the computer has several. |
| `--no-open` | Do not open the browser. |
| `--forget-phones` | Forget all phones and make a new key, so every phone needs a code again. Stop a viewer that is already running first: it knows the old phones until it stops. |

Press Enter in the terminal for a new code, and `q` to stop.

### Which address to type

| The app runs on | Address |
| --- | --- |
| A phone on the same network | The address shown by the viewer |
| iOS simulator, or a macOS, Windows or Linux app on this computer | `127.0.0.1:9394` |
| Android emulator | `10.0.2.2:9394` |
| Android phone connected with a cable | Run `adb reverse tcp:9394 tcp:9394`, then `127.0.0.1:9394` |

If a phone can not connect, check that both devices are on the same network, that
the network lets devices reach each other (guest networks often do not), that the
app may use the local network (iPhone: Settings, Privacy & Security, Local
Network), and that the firewall of the computer allows incoming connections for
`dart`.

## What you can do

- **Look.** Requests have plain names ("Load orders") and results ("Not found"). See
  them as a list, or as a timeline with a row for each part of the app. On the left
  choose a phone, a domain, or only problems, slow or changed requests. Pin the
  domains you care about and hide the others. Search, or filter by status, method
  and GraphQL operation.
- **Open one.** The details show the response first, then the request and the
  headers, with readable names. **Raw** shows the exact text.
- **Copy and keep.** Copy a request as cURL, save one or all requests in the list
  as a HAR file, or save the session and open it again later.
- **Compare.** Choose two requests and see only what is different. The order of the
  fields in JSON makes no difference.
- **Send again.** Repeat a captured request from the phone, as it was or after
  changing it. The new request is linked to the original.
- **Pause and edit.** Stop requests before they are sent, or responses before the
  app gets them, change them and let them go on. In the menu (⋮) of a phone.
- **Change what happens next.** See below.

The last three change what the app does. They stay off until somebody turns on
**Control from computer** on the phone, for this computer only. A release or
profile build turns it off at every restart of the app; a debug build keeps it on
until somebody turns it off, disconnects or forgets the computer.

### Fake, redirect and slow down

Open a request and choose **Change**, or start with **Changes on …** in the menu at
the top right.

| Change | What happens to the requests it fits |
| --- | --- |
| **Fake the response** | The app gets the status, headers and body you write, after a delay if you want. The real server does not get the request. |
| **Redirect to a server** | Another server gets the request, for example a mock server on your computer. |
| **Slow down** | Extra seconds, a limited speed, requests that fail by chance, or offline. |

**Which requests.** A change fits by method, address and the name of a GraphQL
operation, or only GraphQL requests without such a name. In the address, `*` stands
for any text, so `https://api.example.com/orders/*` fits every order. Parameters
behind a `?` only count when the address you write has a `?`. The dialog says how
many requests so far fit.

**In which order.** A request goes through these steps on the phone:

1. Pause and edit, when you paused requests. The next steps see what you changed.
2. The first fake or redirect in the list that fits. Without one, the real server
   answers.
3. The first slowdown in the list that fits. It also slows down a fake response.
4. Pause and edit of the response, when you paused responses.

Requests you send again go through steps 2 and 3 too.

**Nobody should take these for real.** A banner says what is changed on which phone.
The app says the same on its screen, with a button that turns everything off.
Changed requests are marked in the list, in saved sessions and in HAR files.

**When the phone is away.** The changes stay on for one minute after the connection
is lost, so a short break does not send a faked request to the real server. A
connection that breaks without a word, such as when the Wi-Fi goes, counts as lost
after 20 to 40 seconds: on a slow network the phone may need that long to send what
it has. After that they end, and the phone says so. They also end when you stop the
viewer, disconnect, turn off control or restart the app, and never come back by
themselves.

**What another server gets.** `Authorization`, cookies, every field on the standard
list of `SensitiveDataMasker` and every field your app masks are left out of the
address, the headers and the body. The dialog lists them by name for a request the
app made already, and you can allow single ones. Files and bodies that can not be
checked are refused unless you allow that. When the other server sends the app on to
a third one, that one gets none of these fields. Use the network address of your
computer: `localhost` would be the phone itself.

**Slow down is only close to a real slow network.** The app itself waits before and
after a request. It knows nothing about packets or the signal.

You can save the changes of a phone to a file and load them again. Loaded changes
start switched off. Such a file can hold secrets from the responses you faked.

### Keys

| Key | Action |
| --- | --- |
| ↑ ↓, Page Up, Page Down, Home, End | Move through the list |
| ← →, ↑ ↓ on the timeline | Move in time, or to another row |
| T | Change between list and timeline |
| `/` or Ctrl/⌘ F | Search |
| C | Copy as cURL |
| P | Pause or continue the list |
| Ctrl/⌘ K | Clear |
| Esc | Close the details |
| ? | Show all shortcuts |

## Good to know

- **You see what the phone shows.** Values are not hidden, unless the app gave a
  `SensitiveDataMasker` to whatever recorded the request: the Dio interceptor,
  `GraphQLInspectorLink` or `addNewRequest`. Then the viewer gets the masked
  values. The real values stay on the phone. It puts them back by itself when you send a request again or
  edit it, and refuses when it can not be sure which value belongs where.
- **Sending a request again is real.** It can repeat a payment or an order, so
  the viewer always asks first and never repeats anything by itself.
- **A paused request never blocks the app for good.** It continues unchanged after
  60 seconds without an answer (5 minutes once you open it for editing), when the
  connection is lost, when control is turned off, or when the last page of the
  viewer is closed. Nothing is paused while no page is open.
- **Short interruptions do not matter.** The phone connects again by itself and
  sends what was missed.
- **Nothing is sent while no page is open.** The phone keeps its requests until you
  open the viewer in a browser, and then sends them in order. Closing or reloading
  the page loses nothing.
- **The phone keeps the newest 1,000 requests, or about 64 MB of them.** When it
  has to drop older ones, both sides say how many.
- **Large bodies stay on the phone until you open them.** A body larger than 64 KB
  is sent when you open the request, save a HAR file or save the session; the
  viewer keeps it from then on. If the phone cleared its list, restarted or
  disconnected before that, the viewer says the body is no longer available, and
  files say so in its place. When the phone does not send it within 20 s, the
  viewer says so. You can open the request again: a body that comes later is kept. Paused requests always
  come complete.
- **Limits.** A part of a request larger than 10 MB is cut to its first 256 KB.
  The viewer keeps the newest 20,000 requests, or 512 MB.

### What it can not capture

Only requests that your app sends through the `requests_inspector_plus`
interceptor for Dio, its GraphQL link, or `addNewRequest` are shown. Requests from
other apps, native code, web views and other HTTP clients are not. Requests added
with `addNewRequest` and WebSocket messages can only be viewed, not changed or
sent again. Requests of the GraphQL link can not be paused, but the rest works.
Flutter web apps can not connect, because a browser does not let them
check the computer. There is no scripting.

## Security

Captured requests often hold real tokens and personal data, so:

- Phones connect with TLS. The viewer makes its own key and certificate at the first
  start, and the pairing code holds the fingerprint of that certificate. The phone
  checks it before it sends anything, so another device on the network can not
  pretend to be your computer.
- That key and the phones that paired are in `requests_inspector_viewer/phones.json`
  in your folder for settings: `~/Library/Application Support` on macOS, `%APPDATA%`
  on Windows, `$XDG_CONFIG_HOME` or else `~/.config` on Linux. Only your account can open it. Do not share it
  or put it in a backup others can read: with it, another device on the network
  could pretend to be your computer and receive the traffic of your phones. If that
  may have happened, stop the viewer and start it with `--forget-phones`.
- A code works for 10 minutes and allows 5 wrong tries. Without a valid pairing a
  phone connection is refused.
- The page is available on this computer only (`127.0.0.1`) and needs the key that
  is part of its link, so keep that link private. Other websites can not reach it.
  The page loads nothing from the internet.
- Requests are kept in memory and are gone when you stop the command. The browser
  stores only the names of the domains you pinned or hid.
- A saved session, HAR file, file with changes or copied cURL command is readable
  text and can hold secrets. Keep it private and delete it when you are done.
- People who can see your screen or use your account on this computer can see
  everything the viewer shows.

## License

MIT. The page includes React (MIT), the fonts Roboto and Roboto Mono and Material
icons (Apache License 2.0), and code of the Dart SDK and of Dart packages (mostly
BSD). Their licenses are part of the package, and the page shows them under
**Licenses**.

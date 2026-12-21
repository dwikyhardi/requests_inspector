## 0.1.0

First version. The page is a plain web page made with React, so the command
needs only Dart and the package is under 1 MB.

- Tells the phones when a page is open, so that they send requests and pause
  only then.
- Asks the phone for a body larger than 64 KB when somebody opens it, saves it
  as HAR or saves the session, and keeps it from then on. Says so when the
  phone no longer has it, or did not send it within 20 s.
- Reads frames the phone packed with zlib.
- Waits 20 s for the answer to a ping, so a slow network keeps the connection.

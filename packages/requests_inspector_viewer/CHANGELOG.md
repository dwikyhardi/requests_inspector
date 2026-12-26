## Unreleased

- A name with capitals that a loaded rules file allows for a redirect can be
  unchecked.
- The timeline corrects the wrong clock of a phone also when the page was opened
  or reloaded after its first requests, or while the list is paused.
- The list stays paused when the page connects again.
- "Pause and edit" says why the phone could not do it, instead of closing.
- The page forgets the changes of a phone that disconnected, as the command
  does.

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
- A change made from a GraphQL request without an operation name fits only such
  requests, not the named ones on the same address. The dialog shows this as a
  checkbox, and says when the app on the phone is too old for it.
- "Copy as cURL" of an upload has only the name of the file, not its path on the
  phone, and no longer the content type with a wrong boundary. Run it in the
  folder that holds the file.
- Copied text has no control characters, only tabs and line breaks. A cURL
  command writes them as escapes, so that it still sends the same.

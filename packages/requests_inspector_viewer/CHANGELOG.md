## Unreleased

- When a phone comes back before its old connection ended, a waiting action says
  that it may be lost, and a body that was asked for still comes.
- A large body that comes after the time limit is kept, so opening the request
  again shows it.
- Phones with the same name get a number also when one of them disconnected, so
  their requests stay apart in a saved session. "(opened)" is added to a name
  only once. A phone that pairs again keeps its place in the list.
- The note in place of binary data, such as `<binary data, 5 bytes>`, is no longer
  used as the body of a fake response or an edited request, or as the response in
  a HAR file. Needs the next version of `requests_inspector_plus` in the app.
- A whole number over 64 bits typed in the editor is refused, instead of sent
  rounded.
- Stopping the command while an action waits for the phone no longer ends with an
  error. A long name of a phone never ends in half an emoji.
- A file with the paired phones that is damaged or can not be read is no longer
  replaced. The command says so and goes on without it.
- `--forget-phones` stays done when another viewer is still running, and says that
  this one accepts the old phones until it stops. It also says when it could not
  forget them.
- A letter typed in a terminal that does not use UTF-8 no longer stops the
  command.
- On Linux without a desktop, `q` stops the command also while the browser is
  open, and Ctrl+C no longer closes that browser.
- A name with capitals that a loaded rules file allows for a redirect can be
  unchecked.
- The timeline corrects the wrong clock of a phone also when the page was opened
  or reloaded after its first requests, or while the list is paused.
- The list stays paused when the page connects again.
- "Pause and edit" says why the phone could not do it, instead of closing.
- The page forgets the changes of a phone that disconnected, as the command
  does.
- Copying readable values gives exactly their text: with their line breaks, and
  without a space where a long value goes on in the next row.
- Search in the details finds text with quotes, slashes, line breaks and escaped
  letters, and takes a "-" or "_" in front of a word literally. "Next" goes back
  to the only match after scrolling away.
- "Copy as cURL" refuses a request that was too large to be sent completely, and
  a HAR file says in a comment that such a request is not complete.
- A change made from a request with a very long address or operation name fits
  that request. The dialog says when an address is too long to tell whether a
  change fits, and no longer counts requests that changes never touch.
- A refusal of the phone is shown also when its dialog was closed before.
- A request that could not be loaded can be tried again, and is no longer called
  removed. Sending one request again no longer blocks the others.
- The timeline no longer jumps ahead or follows the pointer after a drag that
  ended outside, and its menus open with one click and close when they would
  stay behind.
- Smaller fixes: folding of GraphQL arguments over several lines, emoji at the
  end of a row, empty bodies written over several lines, names with "IDs", the
  warning about ***, and texts in the dialogs for changes and files.
- Only a body that starts like a GraphQL document is shown as one. The document
  leaves comments out, keeps an alias and directives on the line of their field,
  and reads texts with brackets in the arguments.
- cURL and HAR write form fields with lists, nested values or null as the app
  sent them, and the HAR file has them as form fields. For a body of bytes, the
  cURL command names a file such as `3-bytes-body.bin` to put it in, and the HAR
  file has a comment.
- cURL leaves out `Content-Length` in any spelling, and sends empty headers.
  Large numbers in the variables of a GraphQL document stay exact.
- The HAR file has the variables of a request logged as a GraphQL document, no
  `postData` without a body, and the name of this package.
- The cURL command of a GraphQL document that was sent as plain text has that
  text.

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

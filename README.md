# Quote Capture

Select text anywhere on macOS, hold ⌘ and tap C twice: the text is appended to the note
"Quotes" in Apple Notes. Quotes from Safari, Chrome-family browsers and Firefox also get the
page title and link. Everything stays on the Mac; there are no network requests.

```
The quote you copied
— Page title · 3 Dec 2026 at 14:50
https://example.com/post
```

## Install

```bash
./install.sh
```

This builds the app, copies it to `~/Applications`, starts it and adds it to Login Items.
A ❝ appears in the menu bar.

## Permissions

- **Input Monitoring**: needed to notice ⌘C C. The app is ad-hoc signed, so after every
  rebuild remove Quote Capture from System Settings › Privacy & Security › Input Monitoring
  with "−" and grant it again.
- **Automation**: the first capture asks to control Notes and the browser.

## Notes

- Firefox has no scripting for its URL, so the link comes from its session file, which it
  rewrites about every 15 seconds. A Firefox capture can take up to 20 seconds, and private
  windows never get a link.
- Every capture rewrites the Quotes note, so keep images and checklists out of it.
- Log: `~/Library/Logs/QuoteCapture.log`

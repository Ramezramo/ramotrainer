# ramotrainer

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## YouTube Trainer

On Android, open a YouTube link in YouTube Trainer. RamoTrainer looks for a
transcript on the video's public watch page. If YouTube makes it available,
the subtitle lines appear under the player. Tap a word to translate it, or
swipe to move between lines. Use **Paste transcript** if automatic import
doesn't find one.

**Export SRT** saves the subtitle file. **Save video** bookmarks the streaming
link in **Recently Watched**. Playback progress and imported subtitles are
stored on the device and restored when you reopen the video.

Automatic import in the local Chrome preview is optional. In
`chrome://extensions`, use **Load unpacked** to select
`tools/youtube_transcript_extension`, then refresh the preview at
`http://127.0.0.1:8080/`. Android does not require this extension.

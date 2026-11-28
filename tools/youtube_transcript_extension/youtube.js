'use strict';

chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.id !== chrome.runtime.id || message?.type !== 'read-transcript') return;
  globalThis.ramoReadYoutubeTranscript(message.videoId)
    .catch(() => ({error: 'The YouTube transcript panel could not be read.'}))
    .then(respond);
  return true;
});


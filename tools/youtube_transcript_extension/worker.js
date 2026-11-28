'use strict';

const origins = new Set(['http://127.0.0.1:8080', 'http://localhost:8080']);
let activeImport = false;

async function importTranscript(videoId) {
  const url = new URL('https://www.youtube.com/watch');
  url.searchParams.set('v', videoId);
  const tab = await chrome.tabs.create({url: url.href, active: false});
  try {
    await chrome.tabs.update(tab.id, {muted: true});
    const deadline = Date.now() + 8000;
    do {
      try {
        return await chrome.tabs.sendMessage(tab.id, {type: 'read-transcript', videoId});
      } catch {
        await new Promise(resolve => setTimeout(resolve, 250));
      }
    } while (Date.now() < deadline);
    return {error: 'YouTube did not finish loading the transcript page.'};
  } finally {
    await chrome.tabs.remove(tab.id).catch(() => {});
  }
}

chrome.runtime.onMessage.addListener((request, sender, respond) => {
  if (request?.type !== 'import-transcript' || !origins.has(sender.origin) ||
      sender.frameId !== 0 || !/^[\w-]{11}$/.test(request.videoId)) return;
  if (activeImport) {
    respond({error: 'Another transcript is loading. Try again in a moment.'});
    return;
  }
  activeImport = true;
  importTranscript(request.videoId)
    .catch(() => ({error: 'Chrome could not open the YouTube transcript.'}))
    .then(result => {
      activeImport = false;
      respond(result);
    });
  return true;
});

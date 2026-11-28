'use strict';

if (['http://127.0.0.1:8080', 'http://localhost:8080'].includes(location.origin)) {
  window.addEventListener('message', async (event) => {
    if (event.source !== window || event.origin !== location.origin ||
        typeof event.data !== 'string' ||
        !event.data.startsWith('ramotrainer-transcript-request:')) return;

    let request;
    try {
      request = JSON.parse(event.data.slice('ramotrainer-transcript-request:'.length));
    } catch {
      return;
    }
    if (!request || typeof request.id !== 'string' ||
        !/^[\w-]{11}$/.test(request.videoId)) return;

    const reply = result => window.postMessage(
      'ramotrainer-transcript-response:' + JSON.stringify({...result, id: request.id}),
      location.origin,
    );
    reply({pending: true});
    let result;
    try {
      result = await chrome.runtime.sendMessage({
        type: 'import-transcript', videoId: request.videoId,
      });
    } catch {
      result = {error: 'Reload RamoTrainer after enabling the Chrome helper.'};
    }
    reply(result);
  });
}

globalThis.ramoReadYoutubeTranscript = (() => {
'use strict';
const formatRows = rows => rows.map(({time, text}) => time + '\n' + text).join('\n');
const segmentSelector = 'transcript-segment-view-model, ytd-transcript-segment-renderer';

function transcriptRows() {
  return [...document.querySelectorAll(segmentSelector)].flatMap(row => {
    const time = row.querySelector('.ytwTranscriptSegmentViewModelTimestamp, .segment-timestamp')?.textContent.trim();
    const text = row.querySelector(':scope > span, .segment-text')?.textContent.trim();
    return time && text ? [{time, text}] : [];
  });
}

const delay = ms => new Promise(resolve => setTimeout(resolve, ms));

async function waitFor(read, ms) {
  const deadline = Date.now() + ms;
  do {
    const result = read();
    if (result) return result;
    await delay(200);
  } while (Date.now() < deadline);
  return null;
}

async function readTranscript(videoId) {
  if (new URLSearchParams(location.search).get('v') !== videoId) {
    return {error: 'YouTube redirected this video. Open it to check transcript availability.'};
  }
  const findButton = () => [...document.querySelectorAll(
    'ytd-video-description-transcript-section-renderer button',
  )].find(button => !button.disabled && button.getClientRects().length > 0);

  if (transcriptRows().length) return {text: formatRows(transcriptRows())};
  const expand = await waitFor(() => findButton() ||
    document.querySelector('ytd-watch-metadata #description-inline-expander #expand'), 5500);
  if (expand && expand !== findButton()) expand.click();
  const button = await waitFor(findButton, 3500);
  if (!button) return {error: 'YouTube did not offer a transcript for this video.'};
  button.click();

  const rows = await waitFor(() => {
    const loaded = transcriptRows();
    return loaded.length ? loaded : null;
  }, 8500);
  if (!rows) return {error: 'YouTube opened the transcript panel but did not return caption lines.'};
  if (new URLSearchParams(location.search).get('v') !== videoId) {
    return {error: 'The YouTube video changed before the transcript was ready.'};
  }
  return {text: formatRows(rows)};
}
return readTranscript;
})();

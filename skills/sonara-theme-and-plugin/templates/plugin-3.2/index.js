// Minimal Sonara Plugin API 3.2.0 starter

export async function lookupLyrics({ title, artists, album, duration }) {
  if (!title) return null;
  // Replace with your real HTTP lookup (ensure host is listed in permissions.network)
  // Return null if no confident match is found.
  return null;
}

export async function playEnded({ track, startedAt, played }) {
  console.log('playEnded:', track?.title, 'playedSec:', played);
}

export async function testConnection() {
  return { ok: true, message: 'Plugin loaded cleanly (API 3.2.0)' };
}

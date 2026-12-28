// Minimal Sonara Plugin API 3.2.0 starter

export async function lookupLyrics({ title, artists, album, duration }) {
  if (!title) return null;
  // Replace with your real HTTP lookup (ensure host is listed in permissions.network).
  // duration is in milliseconds (0 if unknown). Return null when there is no confident match.
  return null;
}

export async function playEnded({ track, startedAt, played }) {
  console.log("playEnded:", track?.name, "playedMs:", played, "startedAt:", startedAt);
}

export async function testConnection() {
  return { ok: true, message: "Plugin loaded cleanly (API 3.2.0)" };
}

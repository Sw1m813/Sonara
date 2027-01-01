// Public speech sample for testing TV-side search and playback.
export function search({query}) {
  const track = {id:"gnome", name:"Google Gnome", artist:"Speech sample"};
  return {tracks:track.name.toLowerCase().includes(query.toLowerCase()) ? [track] : []};
}
export function stream({id}) {
  if (id !== "gnome") throw new Error("Unknown track");
  return {url:"https://storage.googleapis.com/cloud-samples-data/speech/Google_Gnome.wav",type:"wav"};
}

/// Kinds of errors plugins or sources can throw, matching `throw {code: 'signIn', ...}` in plugins.
enum SourceErrorKind {
  /// Sign-in required.
  signIn,

  /// A required setting is missing (e.g. an API key).
  setup,

  /// This song can't be played (licensing, region, VIP…).
  unavailable,

  /// The source doesn't support this op.
  unsupported,

  /// Other failures.
  failed,
}

class SourceError implements Exception {
  const SourceError(this.kind, [this.reason = '', this.detail = '']);
  final SourceErrorKind kind;

  /// The source's message to the user, e.g. "Please fill in the Cookie in settings".
  final String reason;

  /// Diagnostic detail (for example a plugin stack), never needed for the concise user-facing message.
  final String detail;

  @override
  String toString() => reason.isEmpty
      ? 'SourceError(${kind.name})'
      : 'SourceError(${kind.name}): $reason';
}

/// All op names for a source, which are also the function names plugins can export.
abstract final class Op {
  static const signIn = 'signIn', signOut = 'signOut', account = 'account';

  /// Tries the unsaved values in the settings dialog (Test Connection in plugin settings).
  static const testConnection = 'testConnection';
  static const profile = 'profile';
  static const home = 'home', browse = 'browse';
  static const search = 'search', suggest = 'suggest';
  static const hotSearches = 'hotSearches';
  static const library = 'library';
  static const recent = 'recent', played = 'played';
  static const liked = 'liked', isLiked = 'isLiked', like = 'like';
  static const album = 'album', artist = 'artist';
  static const saveAlbum = 'saveAlbum', followArtist = 'followArtist';
  static const followedArtists = 'followedArtists';
  static const savedAlbums = 'savedAlbums';
  static const playlists = 'playlists', playlist = 'playlist';
  static const savePlaylist = 'savePlaylist';
  static const createPlaylist = 'createPlaylist';
  static const renamePlaylist = 'renamePlaylist';
  static const deletePlaylist = 'deletePlaylist';
  static const addToPlaylist = 'addToPlaylist';
  static const removeFromPlaylist = 'removeFromPlaylist';
  static const movePlaylistTrack = 'movePlaylistTrack';
  static const lyrics = 'lyrics', stream = 'stream';
  static const similar = 'similar';
  static const station = 'station', dislike = 'dislike';
  static const comments = 'comments', postComment = 'postComment';
  static const likeComment = 'likeComment';

  /// Song context menu: plugins add their own items (trackMenu) and run them when clicked (menuAction).
  static const trackMenu = 'trackMenu', menuAction = 'menuAction';

  /// Scrobbling: for a track from any source, nowPlaying is called when it
  /// starts and scrobble once it has been listened to long enough. Every plugin
  /// that exports them is called, not just the current music source.
  static const nowPlaying = 'nowPlaying', scrobble = 'scrobble';

  /// A play finished, was skipped or stopped (plugin API 3.2). Sent once per
  /// started play with the final listening time, even below the scrobble
  /// threshold.
  static const playEnded = 'playEnded';

  /// Independent lyrics provider (plugin API 3.2): looked up by title, artists,
  /// album and duration instead of a track ID.
  static const lookupLyrics = 'lookupLyrics';

  /// Playback state changed (track change, play / pause, seek, stop), e.g. to
  /// show a Discord status. Sent to every plugin that exports it, like
  /// scrobbling.
  static const playback = 'playback';

  /// The current track's lyrics finished loading or changed. Sent only to
  /// plugins that export it and have the `lyrics` player permission.
  static const lyricsChanged = 'lyricsChanged';
}

/// Provisional application name.
///
/// The product name is not fixed yet. Replace this constant together with
/// the platform labels (AndroidManifest.xml / windows runner / pubspec) when
/// the final name is decided.
const String kAppName = 'MusicSync';

/// Version written to state files and the User-Agent sent to MusicBrainz.
const String kAppVersion = '0.1.0';

/// Name used inside the .stignore managed markers.
///
/// This deliberately stays "AppName" because the PC helper (phase 2/3) and
/// the sync-folder starter use the same markers. Renaming the product must
/// update this value and the Python helper at the same time, otherwise the
/// two writers would create two different managed blocks.
const String kManagedBlockName = 'AppName';

const String kManagedBeginMarker = '// BEGIN $kManagedBlockName MANAGED';
const String kManagedEndMarker = '// END $kManagedBlockName MANAGED';

const String kConfigFileName = 'config.json';

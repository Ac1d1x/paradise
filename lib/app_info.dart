/// The app version from pubspec.yaml, kept in step by hand — the same trade
/// the About row in the settings already makes, and there is no runtime way
/// to read pubspec without pulling in a plugin for one string.
const appVersion = '1.20.0';

/// Sent as User-Agent on every ai request unless the user configured one.
const defaultUserAgent = 'Paradise-Client/$appVersion';

/// The repository that publishes releases.
///
/// The old owner name still resolves: GitHub redirects a renamed account, so
/// every request made through it works today. That is exactly why it had to go.
/// The redirect is a courtesy, not a guarantee — the moment someone registers
/// the freed name, the update check starts reading releases from a stranger's
/// repository, and an updater that trusts whoever answers is a supply chain.
const repoSlug = 'Ac1d1x/paradise';

/// The same address for humans. Derived, so the two cannot disagree.
const repoUrl = 'https://github.com/$repoSlug';

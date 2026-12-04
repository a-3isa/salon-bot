/// The owner's public key (Ed25519, base64). Licenses and reset codes are
/// only accepted when they were signed with the matching private key.
///
/// TEMPORARY KEY: its private half was thrown away, so no license can be made
/// for it. Before the first real build the owner runs
/// `dart run tool/make_keys.dart <path>.key` once, keeps that private file
/// safe outside this repo, and pastes the public key printed there below.
const licensePublicKeyBase64 = '1gKL03gTggKoGoMc9un00S0lUploIT5uTwCZ2sk1Dms=';

/// The owner's public key (Ed25519, base64). Licenses and reset codes are
/// only accepted when they were signed with the matching private key.
///
/// Made with `dart run tool/make_keys.dart`. The private half lives outside
/// this repo (never commit it); without it no license or reset code can be
/// made, so keep a backup of that file.
const licensePublicKeyBase64 = 'W5w9bOedh/4xy59DNJvymo7iJptpXso7gvqeHYOxc9Q=';

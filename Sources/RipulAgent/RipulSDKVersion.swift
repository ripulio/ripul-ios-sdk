/// Marketing version of the RipulAgent SDK, surfaced in the inspector's copy output as `sdk: …`
/// so we can always tell which build is actually running on the device. Bump on every release.
/// Kept internal to RipulAgentCore as a computed property (not `package let` in RipulUI) so
/// stamping a release only recompiles this file instead of cascading across RipulAgentCore,
/// RipulCmsUI, and RipulApp (obs_myd9u25q_4013ef80).
var ripulSDKVersion: String { "0.10.51" }

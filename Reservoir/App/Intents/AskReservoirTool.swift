import AppIntents

/// Lets Siri's assistant pass a one-sentence spending question to Ask Reservoir as a tool.
///
/// JP allowed this on 2026-12-25, for this one intent only: Siri's model sees the question and the
/// spoken answer, and Apple may process them on its Private Cloud Compute servers. Reservoir's own
/// work does not change: the answer is still worked out on the phone by the on-device model
/// (`SystemLanguageModel.default`) and Swift, and the app makes no network calls. The question
/// arrives written by another model, so `AskReservoirIntent` caps its length.
///
/// `OnDeviceOnlyGuardTests` allows tool intents in this file and nowhere else.
///
/// The tool protocol is iOS 27.3 and later while the intent is iOS 27.0, so the conformance is a
/// separate availability-limited extension (the `@AppIntent(.tool)` macro cannot be applied to a
/// type that is available earlier).
@available(iOS 27.3, *)
extension AskReservoirIntent: ToolIntent {}

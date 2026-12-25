import Foundation
import StardiveProtocol

/// Conditional domain skill injected only when GarageBand is in front or the user asks about
/// mixing / audio controls — zero prompt/latency cost on unrelated apps.
public enum GarageBandMixSkill {
    public static let bundleID = "com.apple.mobilegarageband"

    private static let triggerKeywords: [String] = [
        "garageband", "garage band", "alchemy", "mix", "mixe", "mixer", "mixage",
        "fader", "pan", "panoramique", "eq", "equaliz", "égalis", "egalis",
        "compresseur", "compressor", "compression", "reverb", "réverb", "echo", "écho",
        "delay", "délai", "mute", "muet", "solo", "bpm", "tempo", "métronome", "metronome",
        "auv3", "audio unit", "plugin", "plug-in", "automation", "synth", "synthé",
        "master", "track volume", "volume piste", "baisse la piste", "monte la piste",
        "boucle", "loop", "piste ",
    ]

    public static func isActive(for request: ModelRequest) -> Bool {
        if request.observation.appBundleID.lowercased().contains("garageband") {
            return true
        }
        let lower = request.instruction.lowercased()
        return triggerKeywords.contains { lower.contains($0) }
    }

    public static func instructions(coordinates: ModelCoordinates = .points) -> String {
        let space = coordinates == .normalized1000 ? "0-1000 coords" : "screen points"
        return """

        GarageBand Mix Control Skill (active — coordinates in \(space)):
        - Layout:
          • Top bar: Play (triangle), Stop (square), Rewind, Record (red circle), Loop, Metronome, Settings gear (Tempo/BPM, Key, Time Signature).
          • Track Controls / Mixer (slider/inspect icon top-left): Track Volume, Pan, Mute (crossed speaker, highlights blue), Solo (headphones, highlights yellow), Track Settings, Plug-ins & EQ (Visual EQ, Compressor, Echo, Reverb, AUv3 extensions via "+"), Automation.
          • On iPad landscape/Split View, mixer drawer can stay open beside tracks; on iPhone compact, open the Track Controls drawer first before adjusting Volume, Pan, or EQ.
          • On Alchemy Synth / Touch Instruments, use `drag` on the XY transform pad and vertical `drag` on rotary knobs.
        - Precision closed-loop mixing (NEVER slam a fader blindly):
          • Elements list appends `[WxH]` to Sliders/Steppers/ValueIndicators — compute `drag` endpoints directly from the element center `(cx, cy)` and its real width `W` / height `H`.
          • Horizontal sliders (Track Volume, Pan, Horizontal EQ): drag RIGHT = louder / Right (R), LEFT = quieter / Left (L).
          • Vertical faders & rotary knobs: drag UP = louder / higher value, DOWN = quieter / lower value.
          • Prefer `drag <from_x> <from_y> <to_x> <to_y>` (spaces, not arrows) with calibrated step size:
            – Subtle tweak (±1 to 2 dB / slight pan): drag ~6% of track length (`duration` 0.4).
            – Medium tweak (±3 to 6 dB): drag ~14% of track length (`duration` 0.45).
            – Large move (>6 dB): drag ~25% max, then re-observe before continuing.
          • Reset fader/pan/EQ band to 0 dB or center: prefer `double_tap <cx> <cy>`.
          • Open track/region context menu (Duplicate, Rename, Automation, Cut/Copy/Delete): use `long_press <cx> <cy> 0.7`.
          • After every `drag`, STOP your batch and inspect the new screenshot/value (e.g. `(-3.2 dB)`). Fine-tune once more if off by >1 dB; stop cleanly when within ±1 dB of the requested target.
        - Mix safety & reporting:
          • ALWAYS emit `confirm "<what>"` right before: Record (red circle), deleting a track/region, resetting a project, or exporting/overwriting.
          • Mute vs Solo: "isole / solo" → headphones Solo; "coupe / mute / tais" → speaker Mute. Verify the button highlight state on screen.
          • Finish with `say` in the user's language reporting the actual value seen on screen (ex: "Piste voix baissée à -3,5 dB" or "Solo activé sur la batterie"), then `done`.
        """
    }
}

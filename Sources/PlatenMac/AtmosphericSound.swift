import Foundation
import SwiftUI

protocol AtmosphericSoundOutput: AnyObject {
    func setAtmosphere(enabled: Bool, volume: Float)
}
enum AtmosphericSynthesis {
    static let duration = 8.0
    // Integer-frequency oscillators and an eight-second envelope meet continuously at the loop seam.
    static func sample(at time: Double) -> Double {
        let envelope = 0.8 + 0.2*cos(2 * .pi * time/duration)
        var sample = 0.035*sin(2 * .pi * 49*time) + 0.012*sin(2 * .pi * 98*time)
        for partial in 0..<24 {
            let frequency = Double(37+partial*13)
            sample += 0.004/(1+Double(partial)*0.15)*sin(2 * .pi * frequency*time+Double(partial)*2.399963)
        }
        return sample*envelope
    }
    static func samples() -> [Float] {
        (0..<Int(duration*TypewriterSynthesis.sampleRate)).map { Float(sample(at:Double($0)/TypewriterSynthesis.sampleRate)) }
    }
    static func gain(atmosphere: AtmosphereSettings, sound: TypewriterSoundSettings, active: Bool) -> Float {
        guard atmosphere.ambientEnabled, sound.enabled, active else { return 0 }
        let volume = atmosphere.ambientVolume.isFinite ? min(1,max(0,atmosphere.ambientVolume)) : 0.22
        return Float(volume*sound.validated().masterVolume)
    }
}
struct AtmosphericAudioStatus: View {
    @ObservedObject var sound: TypewriterSoundController
    var body: some View {
        if let error = sound.errorMessage {
            VText(value:error).font(.system(size:10,design:.monospaced)).fixedSize(horizontal:false,vertical:true)
            Button(v:"Повторить включение звука") { sound.prepare() }.buttonStyle(.plain)
        } else if !sound.settings.enabled {
            VText("Все звуки отключены (Cmd+Shift+M), включая атмосферу.").font(.system(size:10,design:.monospaced))
        }
    }
}

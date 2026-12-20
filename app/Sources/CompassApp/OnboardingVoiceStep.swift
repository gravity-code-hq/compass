import SwiftUI

extension OnboardingView {
    var voiceStep: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(spacing: 18) {
                Image(systemName: "waveform")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(OB.heroInk)
                HStack(spacing: 10) {
                    Text("Hold")
                    if state.companion.talk == .defaultTalk {
                        OBKeycap(text: "⌃ control")
                        Text("+")
                        OBKeycap(text: "space")
                    } else {
                        OBKeycap(text: state.companion.talk.display)
                    }
                    Text("to talk, in any app.")
                }
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(OB.heroInk)
                Text("Release to send your request.")
                    .font(.body).foregroundStyle(OB.heroInk)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .background(OB.sky(scheme), in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .ignore)
            .obLabel("Hold \(state.companion.talk.words) to talk, in any app. Release to send your request. Change the shortcut in Settings > Shortcuts.")

            Text(AppState.transcriptionNote)
                .font(.body).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                .obLabel(AppState.transcriptionNote)

            Divider()

            OBSwitch(title: "Also speak replies", detail: "OpenAI reads replies aloud. The text stays on screen.",
                     isOn: $state.voiceOn, hint: "Sends reply text to OpenAI for speech. Requires an OpenAI API key.")
            if state.voiceOn {
                Button { state.playTestReply() } label: {
                    Label("Play a test reply", systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                }
                .buttonStyle(OBSecondaryButton())
                .disabled(!state.keyIsSaved("OPENAI_API_KEY"))
                .obControl("Play a test reply", hint: "Sends a sample line to OpenAI. No microphone needed.")
                Text(state.replyVoiceNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

import MatuCore
import SwiftUI

/// The meeting page while Matu works on it: the steps, a way into the
/// transcript as soon as it exists, and skeleton lines where the summary
/// will be. Why: the page used to show "No summary yet" and a Summarise
/// again button while a summary was already being written.
struct ProcessingStepsView: View {
    let model: AppModel
    let meeting: Meeting
    let openTranscript: () -> Void

    var body: some View {
        let has = model.hasTranscript(meeting.id)
        let steps = ProcessingSteps.pageSteps(status: meeting.status, hasTranscript: has,
                                              findsVoices: model.voiceRecognition == .on)
        VStack(alignment: .leading, spacing: Ros.space(.s3)) {
            VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                ForEach(steps, id: \.title) { step in
                    HStack(spacing: Ros.space(.s2)) {
                        icon(step.state).frame(width: 16)
                        Text(step.title).rosText(.m, step.state == .pending ? .muted : .text)
                        Spacer()
                        Text(word(step.state)).rosText(.xs, .muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if has {
                Button("The transcript is ready. Read it now →", action: openTranscript)
                    .buttonStyle(QuietButtonStyle(ink: .accent, size: .m))
            }
            VStack(alignment: .leading, spacing: Ros.space(.s2)) {
                ForEach([0.9, 0.75, 0.82, 0.5], id: \.self) { w in
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: Theme.Radius.small).fill(Color.ros(.band))
                            .frame(width: g.size.width * w, height: 10)
                    }
                    .frame(height: 10)
                }
            }
            .padding(.top, Ros.space(.s2))
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func icon(_ s: ProcessingStep.State) -> some View {
        switch s {
        case .done: Image(systemName: "checkmark.circle").foregroundStyle(Color.ros(.goodMark))
        case .active: ProgressView().controlSize(.small).scaleEffect(0.6)
        case .pending: Image(systemName: "circle").foregroundStyle(Color.ros(.dim))
        case .failed: Image(systemName: "xmark.circle").foregroundStyle(Color.ros(.badMark))
        }
    }

    private func word(_ s: ProcessingStep.State) -> String {
        switch s {
        case .done: return "Done"
        case .active: return "Working"
        case .pending: return "Waiting"
        case .failed: return "Failed"
        }
    }
}

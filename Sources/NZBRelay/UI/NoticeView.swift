import SwiftUI

struct Notice {
    let text: String
    let isError: Bool

    init(text: String.LocalizationValue, isError: Bool) {
        self.text = L(text)
        self.isError = isError
    }

    init(error: any Error) {
        text = error.localizedDescription
        isError = true
    }
}

struct NoticeView: View {
    let notice: Notice

    var body: some View {
        Label(notice.text, systemImage: notice.isError ? "exclamationmark.circle" : "info.circle")
            .font(.system(size: 13)).textSelection(.enabled)
            .foregroundStyle(notice.isError ? Color.orange : Color.secondary)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background((notice.isError ? Color.orange : Color.secondary).opacity(0.08), in: RelayControlShape.notice)
            .modifier(RelayControlBorder(shape: RelayControlShape.notice, tint: notice.isError ? .orange : .secondary))
    }
}

//
//  TransferCard.swift
//  Rayon
//
//  The transfer in progress: the file, how many of how many, the speed, and
//  Cancel.
//

import RayonModule
import SwiftUI

struct TransferCard: View {
    @ObservedObject var context: FileTransferContext

    var body: some View {
        let transfer = context.transfer
        let total = transfer.total
        var detail: [String] = []
        if total.totalUnitCount > 1 {
            detail.append(String(localized: "\(total.completedUnitCount) of \(total.totalUnitCount)"))
        }
        if transfer.bytesPerSecond > 0 {
            detail.append(RXFormat.rateString(Double(transfer.bytesPerSecond)))
        }
        let name = transfer.file.isEmpty
            ? (context.currentHint.isEmpty ? String(localized: "Working…") : context.currentHint)
            : URL(fileURLWithPath: transfer.file).lastPathComponent
        return VStack(alignment: .leading, spacing: RX.Space.s2) {
            // Once a file is named below, what is done to it: "Deleting...".
            CapsLabel(verbatim: transfer.file.isEmpty || context.currentHint.isEmpty ? String(localized: "Transfer") : context.currentHint)
                .frame(minHeight: RX.controlHeight)
            ProgressRowView(
                title: name,
                detail: detail.joined(separator: " · "),
                fraction: transfer.fraction,
                cancel: transfer.isCancelable && context.continueCurrentProgress
                    ? { context.continueCurrentProgress = false }
                    : nil
            )
        }
        .rxCard()
    }
}

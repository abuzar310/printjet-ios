import Foundation

/// What Cancel print managed to stop, for the "Print cancelled" screen and the Live Activity.
struct StopReport: Equatable {
    enum Kind: Equatable {
        /// Stopped before anything went to the printer.
        case nothingSent
        /// The printer cancelled its job (Cancel-Job accepted).
        case stopped
        /// The printer had already finished the job.
        case alreadyFinished
        /// The printer says the job can't be cancelled now.
        case notPossible
        /// The printer turned the request down, with its reason.
        case refused(String)
        /// The cancel request got no answer.
        case noAnswer
        /// The upload was cut before the printer named the job, and Get-Jobs didn't find it.
        case stoppedSending
        /// AirPrint has the job; iOS gives apps no way to cancel it.
        case airPrint
    }

    var kind: Kind
    /// Sheets the printer says it printed (job-media-sheets-completed).
    var sheetsDone: Int? = nil
    /// How much of the job had been sent.
    var percentSent: Int? = nil
    /// The job's state at the printer afterwards (7 cancelled, 9 printed).
    var jobState: Int? = nil

    /// Which part of the job was stopped.
    enum Part {
        /// A one-pass job.
        case whole
        /// Two-sided by hand, while side 1 was being prepared or sent.
        case sideOne
        /// Two-sided by hand, waiting for the stack to be turned over: side 1 is at the printer.
        case turnOver
        /// Two-sided by hand, while side 2 was being sent.
        case sideTwo
    }

    /// Whether the cancelled part had reached the printer (or AirPrint).
    var reachedPrinter: Bool { kind != .nothingSent }

    /// What the cancelled job's screen says. [sheets]: sheets in the part that was stopped.
    func message(sheets: Int?, part: Part) -> String {
        switch part {
        case .whole:
            return printerLine(sheets: sheets)
        case .sideOne:
            return reachedPrinter ? printerLine(sheets: sheets) + " Side 2 won't print." : printerLine(sheets: sheets)
        case .turnOver:
            switch kind {
            case .alreadyFinished: return "Side 1 had already printed. Side 2 won't print."
            case .stopped:
                if let done = sheetsDone, let total = sheets, done > 0, done < total {
                    return "The printer stopped side 1 after \(done) of \(total) sheets. Side 2 won't print."
                }
                return "The printer cancelled side 1. Side 2 won't print."
            default: return printerLine(sheets: sheets) + " Side 2 won't print."
            }
        case .sideTwo:
            if !reachedPrinter { return "Side 1 printed. Side 2 was stopped before anything was sent." }
            return "Side 1 printed. " + printerLine(sheets: sheets)
        }
    }

    /// Side 2 was dropped at the turn-over, and PrintJet had no direct job for side 1 to cancel.
    static let sideTwoDropped = "Side 2 won't print. If side 1 is still coming out, press Cancel on the printer."

    private func printerLine(sheets: Int?) -> String {
        switch kind {
        case .nothingSent:
            return "Nothing was sent to the printer."
        case .stopped:
            if let done = sheetsDone, let total = sheets, done > 0, done < total {
                return "Stopped after \(done) of \(total) sheets. A sheet already printing may still come out."
            }
            return "The printer cancelled the job. Pages already sent to it may still come out."
        case .alreadyFinished:
            return "The printer had already finished the job."
        case .notPossible:
            return "The printer says the job can't be cancelled now. If pages keep coming out, press Cancel on the printer."
        case .refused(let why):
            return "The printer didn't cancel the job (\(why)). To stop it, press Cancel on the printer."
        case .noAnswer:
            return "The printer didn't answer. If pages keep coming out, press Cancel on the printer."
        case .stoppedSending:
            let at = percentSent.map { " at \($0)%" } ?? ""
            return "Stopped sending\(at). If the printer prints part of it, press Cancel on the printer."
        case .airPrint:
            return Printing.cannotCancel
        }
    }
}

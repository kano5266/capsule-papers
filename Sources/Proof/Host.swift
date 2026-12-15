import Foundation

/// A trial's copy has its own, so its requests reach it alone.
let bundleID = Bundle.main.bundleIdentifier ?? "local.proof.reader"

/* the public Proof has its Chat when built with PROOF_CHAT (its own builds); Papers' public build has its own */
let proofHasChat = false
var proofChatOn: Bool { false }
/// As Papers lays a paper's folder out.
func isPaper(_ pdf: URL) -> Bool { FileManager.default.fileExists(atPath: pdf.deletingPathExtension().appendingPathExtension("bib").path) }

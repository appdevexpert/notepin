import FoundationModels
import Foundation
let sys = SystemLanguageModel.default
print("on-device availability:", sys.availability)
print("on-device contextSize:", sys.contextSize)
let pcc = PrivateCloudComputeLanguageModel()
print("PCC availability:", pcc.availability)
do { print("PCC contextSize:", try await pcc.contextSize) } catch { print("PCC contextSize error:", error) }
print("PCC quota:", pcc.quotaUsage)

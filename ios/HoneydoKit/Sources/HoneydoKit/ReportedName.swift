import Foundation

extension Error {
  // What every report of the app's own calls an error: its domain and code, which tell apart errors
  // of one type, such as NSError. Its description stays out, since that can quote the database.
  var reportedName: String {
    let error = self as NSError
    return "\(error.domain) \(error.code)"
  }
}

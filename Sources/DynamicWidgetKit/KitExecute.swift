import OpenUI

/// Calls a function in the program's actions.js with optional JSON arguments.
@OpenUIAction
struct Execute {
    var function: String
    var args: OpenUIValue?
}

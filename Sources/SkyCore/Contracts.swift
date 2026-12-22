import Foundation

// MARK: - Geometry
// All coordinates are screen points on the main display, origin top-left.
// Screenshots are delivered at point resolution, so image pixel == screen point.

public struct Point: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct Rect: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var center: Point { Point(x: x + width / 2, y: y + height / 2) }
    public func contains(_ p: Point) -> Bool {
        p.x >= x && p.x <= x + width && p.y >= y && p.y <= y + height
    }
}

// MARK: - Command DSL

public enum MouseButton: String, Equatable, Codable, Sendable { case left, right }

/// One line of the model's command stream. See docs/superpowers/specs for the grammar.
public enum Command: Equatable, Sendable {
    // pointer
    case click(Point, button: MouseButton, count: Int)   // click / double_click / triple_click / right_click
    case move(Point)
    case drag(Point, Point)
    case scroll(at: Point, dx: Int, dy: Int)              // lines; positive dy scrolls the view down
    // keyboard
    case type(String)
    case key(String)                                      // e.g. "cmd+shift+t", "return"
    // accessibility actions on outline ids
    case press(Int)
    case set(Int, String)
    case focus(Int)
    // helpers
    case openApp(String)
    case openURL(String)
    case wait(Double)
    case waitChange(Double)
    // files
    case find(String)                                     // Spotlight search; results come back as text
    case openFile(String)                                 // open a document or folder with its default app
    case reveal(String)                                   // show a file or folder in Finder
    // long-term memory
    case remember(String)
    case forget(String)                                   // memory id ("m12") or text
    // guide overlays
    case circle(Point, radius: Double, label: String?)
    case highlight(Rect, label: String?)
    case arrow(Point, Point, label: String?)
    case label(Point, String)
    case clear
    // conversation / control
    case say(String)
    case confirm(String)
    case ask(String)
    case yesNo(String)                                    // a yes/no question about a candidate; no approval for irreversible steps
    case look
    case done(String)
    case fail(String)

    /// Commands after which the client must stop executing the current reply and start a new turn.
    public var endsTurn: Bool {
        switch self {
        case .look, .done, .fail, .ask, .find: return true      // find: the results arrive with the next turn
        default: return false
        }
    }

    /// Commands that end the whole task.
    public var endsTask: Bool {
        switch self {
        case .done, .fail: return true
        default: return false
        }
    }

    /// Commands that synthesize input or otherwise change the machine (subject to safety checks and user-interrupt).
    public var isAction: Bool {
        switch self {
        case .click, .move, .drag, .scroll, .type, .key, .press, .set, .focus, .openApp, .openURL, .openFile, .reveal: return true
        default: return false
        }
    }

    /// Guide overlay drawing commands.
    public var isOverlay: Bool {
        switch self {
        case .circle, .highlight, .arrow, .label, .clear: return true
        default: return false
        }
    }
}

public struct ParseError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// A complete line from the model with its parse result. Blank lines and markdown code fences are skipped by the parser.
public struct ParsedLine: Equatable, Sendable {
    public var raw: String
    public var result: Result<Command, ParseError>
    /// For `press #ID "title"` / `focus #ID "title"`: the title the model expects that element to have.
    public var expectedTitle: String?
    public init(raw: String, result: Result<Command, ParseError>, expectedTitle: String? = nil) {
        self.raw = raw; self.result = result; self.expectedTitle = expectedTitle
    }
}

// MARK: - Perception

public struct Frame: Sendable {
    public var jpeg: Data
    public var width: Int        // pixels == points
    public var height: Int
    public var timestamp: Date
    public init(jpeg: Data, width: Int, height: Int, timestamp: Date) {
        self.jpeg = jpeg; self.width = width; self.height = height; self.timestamp = timestamp
    }
}

public struct AXElementInfo: Equatable, Codable, Sendable {
    public var id: Int
    public var role: String          // short role, e.g. "button", "textfield", "link", "menuitem", "checkbox"
    public var title: String         // best label: title / description / placeholder / help
    public var value: String?        // current value, truncated
    public var frame: Rect
    public var enabled: Bool
    public var focused: Bool
    public var secure: Bool          // password field
    public init(id: Int, role: String, title: String, value: String? = nil, frame: Rect,
                enabled: Bool = true, focused: Bool = false, secure: Bool = false) {
        self.id = id; self.role = role; self.title = title; self.value = value; self.frame = frame
        self.enabled = enabled; self.focused = focused; self.secure = secure
    }
}

public struct Observation: Sendable {
    public var frame: Frame?                 // nil when no image was requested
    public var screenSize: Point             // main display size in points (x = width, y = height)
    public var appName: String
    public var bundleID: String
    public var windowTitle: String
    public var elements: [AXElementInfo]     // interactive elements of the frontmost window, capped
    public var secureInputActive: Bool       // Secure Event Input on, or focused element is a secure field
    public var cursor: Point
    public init(frame: Frame?, screenSize: Point, appName: String, bundleID: String, windowTitle: String,
                elements: [AXElementInfo], secureInputActive: Bool, cursor: Point) {
        self.frame = frame; self.screenSize = screenSize; self.appName = appName; self.bundleID = bundleID
        self.windowTitle = windowTitle; self.elements = elements
        self.secureInputActive = secureInputActive; self.cursor = cursor
    }
    public func element(_ id: Int) -> AXElementInfo? { elements.first { $0.id == id } }
    /// Topmost (smallest-area) element containing the point, if any.
    public func element(at p: Point) -> AXElementInfo? {
        elements.filter { $0.frame.contains(p) }
            .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }
}

public protocol Perceiver: AnyObject, Sendable {
    /// Current state of the desktop. Element ids are valid until the next `observe` call.
    func observe(includeImage: Bool) async throws -> Observation
    /// Returns once the screen has not changed for `quiet` seconds, or after `timeout`.
    func waitForSettle(quiet: Double, timeout: Double) async
    /// Returns true as soon as the screen changes, false after `timeout`.
    func waitForChange(timeout: Double) async -> Bool
}

// MARK: - Action

public struct ActionError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public protocol Actuator: AnyObject, Sendable {
    /// Executes a command for which `isAction` is true. Throws ActionError on failure.
    /// `press`/`set`/`focus` refer to element ids from the most recent `Perceiver.observe`.
    func perform(_ command: Command) async throws
    /// Releases any held buttons/modifiers. Called on abort.
    func releaseAll() async
}

// MARK: - File search

public struct FileHit: Equatable, Codable, Sendable {
    public var path: String          // absolute
    public var isFolder: Bool
    public var modified: Date?
    public init(path: String, isFolder: Bool, modified: Date? = nil) {
        self.path = path; self.isFolder = isFolder; self.modified = modified
    }
}

public protocol FileSearcher: AnyObject, Sendable {
    /// Best matches for a free-text query (file and folder names first, then contents), most relevant first.
    func search(_ query: String, limit: Int) async -> [FileHit]
}

// MARK: - Brain

public struct BrainMessage: Sendable {
    public var text: String
    public var imageJPEG: Data?
    public init(text: String, imageJPEG: Data? = nil) { self.text = text; self.imageJPEG = imageJPEG }
}

public struct BrainUsage: Equatable, Codable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUSD: Double
    public init(inputTokens: Int = 0, outputTokens: Int = 0, cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0, costUSD: Double = 0) {
        self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.cacheWriteTokens = cacheWriteTokens; self.costUSD = costUSD
    }
}

public enum BrainEvent: Equatable, Sendable {
    case textDelta(String)
    case turnEnd(BrainUsage)
}

public struct BrainError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// A conversation with the model. One instance == one conversation with persistent context.
public protocol Brain: AnyObject, Sendable {
    /// Launches the backend. Safe to call before the first message to pre-warm.
    func start() async throws
    /// Sends one user turn and streams the reply. The stream finishes after `.turnEnd`.
    /// Cancelling the consuming task must interrupt generation.
    func send(_ message: BrainMessage) -> AsyncThrowingStream<BrainEvent, Error>
    func shutdown() async
}

public struct BrainConfig: Equatable, Codable, Sendable {
    public var model: String            // "haiku" | "sonnet" | "opus" | full id
    public var systemPrompt: String
    public var claudePath: String?      // nil = resolve from PATH / well-known locations
    public var effort: String?          // nil = CLI default
    public init(model: String, systemPrompt: String, claudePath: String? = nil, effort: String? = nil) {
        self.model = model; self.systemPrompt = systemPrompt; self.claudePath = claudePath; self.effort = effort
    }
}

// MARK: - UI hooks used by the agent loop

public enum AgentPhase: String, Codable, Sendable { case idle, thinking, acting, waitingForUser, paused, finished }

public protocol AgentUI: AnyObject, Sendable {
    func phaseChanged(_ phase: AgentPhase) async
    /// Draw a guide overlay command (`isOverlay` is true).
    func overlay(_ command: Command) async
    /// The agent is about to act at this point (for the agent-cursor halo). nil = no location.
    func willAct(_ command: Command, at point: Point?) async
    func say(_ text: String) async
    /// Ask the user to approve an irreversible step. Returns true if approved.
    func confirm(_ question: String) async -> Bool
    /// Ask the user a question. nil = no answer available (headless) or cancelled.
    func ask(_ question: String) async -> String?
    /// Ask a yes/no question — by panel, or spoken and answered by voice. `irreversible` marks an approval
    /// for a step that cannot be undone (stricter presentation). The remark carries anything the user said
    /// beyond yes or no ("no, take the other one").
    func yesNo(_ question: String, irreversible: Bool) async -> YesNoAnswer
}

public struct YesNoAnswer: Equatable, Sendable {
    public var yes: Bool
    public var remark: String?
    public init(yes: Bool, remark: String? = nil) { self.yes = yes; self.remark = remark }
}

public extension AgentUI {
    /// Default: the plain confirmation panel, no remark.
    func yesNo(_ question: String, irreversible: Bool) async -> YesNoAnswer {
        YesNoAnswer(yes: await confirm(question))
    }
}

/// Reports physical (non-synthetic) user input so the loop can yield control.
public protocol UserActivitySource: AnyObject, Sendable {
    /// Seconds since the last physical mouse/keyboard input from the human.
    func secondsSinceUserInput() -> Double
    /// Tell the monitor that synthetic input is being generated now (so it is not mistaken for the user).
    func noteSyntheticInput()
    /// Forget physical input seen so far (used after the user answered one of our own prompts).
    func forgetUserInput()
}

public extension UserActivitySource {
    func forgetUserInput() {}
}

// MARK: - Tasks

public enum TaskMode: String, Codable, Sendable { case doIt = "do", guide }

public enum TaskStatus: String, Codable, Sendable { case running, done, failed, stopped, needsInput }

public struct TaskRequest: Codable, Sendable {
    public var prompt: String
    public var mode: TaskMode
    public var model: String
    public var maxTurns: Int
    public var maxSeconds: Double
    public var confirmPolicy: ConfirmPolicy
    /// Apps the agent must not operate in this task (e.g. the terminal that hosts the calling Claude Code session).
    public var protectedBundleIDs: [String]
    /// Hands-free: questions are spoken and answered by voice, results are read out.
    public var voice: Bool?
    public init(prompt: String, mode: TaskMode = .doIt, model: String = "haiku", maxTurns: Int = 60,
                maxSeconds: Double = 600, confirmPolicy: ConfirmPolicy = .ask, protectedBundleIDs: [String] = []) {
        self.prompt = prompt; self.mode = mode; self.model = model; self.maxTurns = maxTurns
        self.maxSeconds = maxSeconds; self.confirmPolicy = confirmPolicy; self.protectedBundleIDs = protectedBundleIDs
    }
}

public enum ConfirmPolicy: String, Codable, Sendable { case ask, allow, deny }

public struct TaskResult: Codable, Sendable {
    public var id: String
    public var status: TaskStatus
    public var summary: String
    public var turns: Int
    public var actions: Int
    public var seconds: Double
    public var usage: BrainUsage
    public init(id: String, status: TaskStatus, summary: String, turns: Int, actions: Int, seconds: Double, usage: BrainUsage) {
        self.id = id; self.status = status; self.summary = summary; self.turns = turns
        self.actions = actions; self.seconds = seconds; self.usage = usage
    }
}

/// Events emitted by the agent loop, for traces, IPC subscribers and the UI transcript.
public enum AgentEvent: Sendable {
    case taskStarted(id: String, request: TaskRequest)
    case turnStarted(turn: Int)
    case observed(turn: Int, observation: Observation, message: String)   // what the model is shown this turn (frame, outline, text)
    case modelText(String)                                   // raw streamed text
    case command(raw: String, outcome: String)               // "ok" | "error: …" | "skipped: …"
    case userInterrupted
    case turnEnded(turn: Int, seconds: Double, usage: BrainUsage)
    case taskEnded(TaskResult)
}

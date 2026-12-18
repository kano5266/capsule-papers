import Foundation
import Network

package final class LocalServer: @unchecked Sendable {   /* its state is touched on its queue only */
  package enum State: Equatable { case starting, listening, taken, failed(String), off }
  package struct Request {
    package var method = "", path = "", query: [String: String] = [:], headers: [String: String] = [:], body = Data()
    package var json: Any? { try? JSONSerialization.jsonObject(with: body) }
  }
  package typealias Reply = (_ code: Int, _ type: String?, _ body: Data) -> Void

  package let port: UInt16
  private let queue: DispatchQueue
  private let headers: (Request) -> String   /* sent with each answer: a button's page its leave to read the answer */
  package var onState: (State) -> Void = { _ in }
  /* the answer is given on the queue, now or later */
  package var handle: (Request, @escaping Reply) -> Void = { _, reply in reply(501, nil, Data()) }
  private var listener: NWListener?
  private var stopped = false

  package init(port: UInt16, queue: DispatchQueue, headers: @escaping (Request) -> String = { _ in "" }) {
    self.port = port; self.queue = queue; self.headers = headers
  }

  package func start() {
    queue.async { self.stopped = false; if self.listener == nil { self.onState(.starting); self.listen() } }
  }
  package func stop() {
    queue.async { self.stopped = true; self.listener?.cancel(); self.listener = nil; self.onState(.off) }
  }

  private var retry = 3.0
  private func listen() {
    let params = NWParameters.tcp
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
    params.allowLocalEndpointReuse = true
    guard let l = try? NWListener(using: params) else { onState(.failed(String(localized: "could not listen"))); return }
    listener = l
    l.newConnectionHandler = { [weak self] c in self?.serve(c) }
    l.stateUpdateHandler = { [weak self] s in
      guard let self else { return }
      switch s {
      case .ready: self.retry = 3; self.onState(.listening)
      case .failed(let e), .waiting(let e):
        l.cancel(); self.listener = nil
        if case .posix(let code) = e, code == .EADDRINUSE { self.onState(.taken) } else { self.onState(.failed("\(e)")) }
        self.queue.asyncAfter(deadline: .now() + self.retry) { if self.listener == nil, !self.stopped { self.listen() } }
        self.retry = min(self.retry * 2, 30)
      default: break
      }
    }
    l.start(queue: queue)
  }

  private func serve(_ c: NWConnection) {
    c.start(queue: queue)
    read(c, Received())
  }

  /* a class, as a value passed on would be copied whole at each piece of a large PDF */
  private final class Received { var data = Data() }

  private func read(_ c: NWConnection, _ buf: Received) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
      guard let self else { return }
      if let data { buf.data.append(data) }
      if let req = Self.parse(buf.data) {
        self.handle(req) { code, type, body in self.respond(c, req, code, type, body) }
      } else if done || error != nil || buf.data.count > 512 << 20 {
        c.cancel()
      } else {
        self.read(c, buf)
      }
    }
  }

  /* nil while more is to come */
  private static func parse(_ buf: Data) -> Request? {
    guard let end = buf.range(of: Data("\r\n\r\n".utf8)) else { return nil }
    let head = String(decoding: buf[buf.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
    let first = head.first?.split(separator: " ") ?? []
    guard first.count >= 2 else { return Request(method: "BAD") }
    var r = Request(method: String(first[0]))
    let target = URLComponents(string: String(first[1]))
    r.path = target?.path ?? String(first[1])
    for q in target?.queryItems ?? [] { r.query[q.name] = q.value ?? "" }
    for line in head.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      r.headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    let length = Int(r.headers["content-length"] ?? "0") ?? 0
    let bodyStart = end.upperBound
    guard buf.count - (bodyStart - buf.startIndex) >= length else { return nil }
    r.body = buf.subdata(in: bodyStart..<(bodyStart + length))
    return r
  }

  private func respond(_ c: NWConnection, _ req: Request, _ code: Int, _ type: String?, _ body: Data) {
    var head = "HTTP/1.1 \(code) \(Self.reason[code] ?? "OK")\r\n" + headers(req)
    if let type { head += "Content-Type: \(type)\r\n" }
    head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
    c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
  }
  private static let reason = [200: "OK", 201: "Created", 202: "Accepted", 204: "No Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found",
                               405: "Method Not Allowed", 409: "Conflict", 500: "Internal Server Error", 501: "Not Implemented"]

  /* a page whose address was made to point here (DNS rebinding) still names its own host */
  package static func fromLoopback(_ r: Request) -> Bool {
    r.headers["host"].map { $0.wholeMatch(of: #/(?i)(127\.0\.0\.1|\[::1\]|localhost)(:[0-9]+)?/#) != nil } ?? false
  }
  /* a request with no Origin is no page's (an agent, curl); an Origin must name the loopback whole, as anyone can
     register a site named http://127.0.0.1.example */
  package static func fromNoStrangerPage(_ r: Request) -> Bool {
    r.headers["origin"].map { $0.wholeMatch(of: #/(?i)http://(127\.0\.0\.1|\[::1\]|localhost)(:[0-9]+)?/#) != nil } ?? true
  }
}

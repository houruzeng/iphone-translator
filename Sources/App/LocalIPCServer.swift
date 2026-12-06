import Foundation
import Network

/// 監聽 127.0.0.1:49213 的輕量本機 HTTP 伺服器，
/// 讓 BroadcastExtension 免依賴 App Group 權限即可將 OCR 文字與影片 WAV 音訊傳回主 App。
final class LocalIPCServer {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "slt.ipc.server", qos: .userInitiated)
    private let onPayload: (BroadcastPayload) -> BroadcastStatusResponse

    init(onPayload: @escaping (BroadcastPayload) -> BroadcastStatusResponse) {
        self.onPayload = onPayload
    }

    func start() {
        guard listener == nil else { return }
        guard let port = NWEndpoint.Port(rawValue: AppConstants.ipcPort) else { return }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)

        do {
            let listener = try NWListener(using: params)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.listener?.cancel()
                    self?.listener = nil
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            // 若埠號暫時被占用，等待下次前景喚醒重試
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(connection: connection, buffer: Data())
    }

    private func receiveHTTPRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data, !data.isEmpty {
                accumulated.append(data)
            }

            if let bodyData = self.extractCompletedHTTPBody(from: accumulated) {
                let statusResponse: BroadcastStatusResponse
                if let payload = try? JSONDecoder().decode(BroadcastPayload.self, from: bodyData) {
                    statusResponse = self.onPayload(payload)
                } else {
                    statusResponse = BroadcastStatusResponse(ok: false, captureMode: .autoBoth, speedProfile: .turbo, forceOCRToken: 0)
                }
                self.sendJSONResponse(statusResponse, over: connection)
                return
            }

            if isComplete || error != nil || accumulated.count > 2_000_000 {
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(connection: connection, buffer: accumulated)
        }
    }

    private func extractCompletedHTTPBody(from data: Data) -> Data? {
        guard let separator = "\r\n\r\n".data(using: .utf8),
              let headerEndRange = data.range(of: separator) else {
            return nil
        }

        let headerData = data.subdata(in: 0..<headerEndRange.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            return nil
        }

        var contentLength = 0
        for line in headerString.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let valueStr = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                contentLength = Int(valueStr) ?? 0
                break
            }
        }

        let bodyStart = headerEndRange.upperBound
        let availableBodyCount = data.count - bodyStart
        guard availableBodyCount >= contentLength else {
            return nil
        }
        return data.subdata(in: bodyStart..<(bodyStart + contentLength))
    }

    private func sendJSONResponse(_ payload: BroadcastStatusResponse, over connection: NWConnection) {
        let body = (try? JSONEncoder().encode(payload)) ?? Data("{}".utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var responseData = Data(header.utf8)
        responseData.append(body)

        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

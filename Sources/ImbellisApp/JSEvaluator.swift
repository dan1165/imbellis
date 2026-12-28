import Foundation
import JavaScriptCore
import Darwin

/// In-process JavaScript evaluator backed by JavaScriptCore.
///
/// yt-dlp's EJS solver builds a self-contained script that prints its JSON result
/// with `console.log(...)`. This evaluator captures those logs and returns them as
/// a string. It also hosts the BotGuard/PO-token snippets used by the YouTube
/// helper. All access is serialized by `lock`, so it is safe to call from the
/// Python worker queue (never the main thread required).
final class JSEvaluator: @unchecked Sendable {
    static let shared = JSEvaluator()

    private let lock = NSLock()
    private var context: JSContext?
    private var buffer = ""

    private init() {}

    func evaluate(_ script: String, timeoutMs: Double) -> String {
        lock.lock()
        defer { lock.unlock() }
        ensureEnvironmentLocked()
        guard let context else { return "__IMBELLIS_JS_ERROR__JavaScriptCore context unavailable" }
        buffer = ""
        context.exception = nil
        context.evaluateScript(script)
        if let exception = context.exception {
            let message = exception.toString() ?? "unknown JavaScript error"
            buffer = ""
            return "__IMBELLIS_JS_ERROR__" + message
        }
        return buffer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func ensureEnvironmentLocked() {
        guard context == nil else { return }
        guard let ctx = JSContext() else { return }
        context = ctx

        // console.log / warn / error -> Swift capture buffer
        let logImpl: @convention(block) (String) -> Void = { [weak self] joined in
            self?.buffer += joined + "\n"
        }
        ctx.setObject(logImpl, forKeyedSubscript: "__imbellis_log_impl" as NSString)

        // atob / btoa
        let atob: @convention(block) (String) -> String = { value in
            // Accept both padded and unpadded base64; normalize whitespace.
            var text = value.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
            while text.count % 4 != 0 { text += "=" }
            return Data(base64Encoded: text, options: [.ignoreUnknownCharacters])
                .flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
        }
        let btoa: @convention(block) (String) -> String = { value in
            (value.data(using: .isoLatin1) ?? Data()).base64EncodedString()
        }
        ctx.setObject(atob, forKeyedSubscript: "atob" as NSString)
        ctx.setObject(btoa, forKeyedSubscript: "btoa" as NSString)

        let bootstrap = #"""
        var globalThis = this;
        var self = this;
        var window = this;
        var console = {
          log: function() {
            var parts = Array.prototype.slice.call(arguments).map(function(a) {
              try { return typeof a === 'string' ? a : JSON.stringify(a); } catch (e) { return String(a); }
            });
            __imbellis_log_impl(parts.join(' '));
          },
          warn: function() { console.log.apply(console, arguments); },
          error: function() { console.log.apply(console, arguments); },
          info: function() { console.log.apply(console, arguments); },
          debug: function() { console.log.apply(console, arguments); }
        };
        var navigator = { userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15', languages: ['en-US', 'en'], language: 'en-US', platform: 'iPhone' };
        var location = { href: 'https://www.youtube.com/', origin: 'https://www.youtube.com', protocol: 'https:' };
        function setTimeout(fn) {
          var args = Array.prototype.slice.call(arguments, 2);
          try { if (typeof fn === 'function') fn.apply(null, args); } catch (e) { console.log('__IMBELLIS_TIMER_ERROR__' + e); }
          return 0;
        }
        function clearTimeout() {}
        function setInterval(fn) { return setTimeout(fn); }
        function clearInterval() {}
        function queueMicrotask(fn) { try { fn(); } catch (e) { console.log('__IMBELLIS_MICROTASK_ERROR__' + e); } }
        var performance = { now: function() { return Date.now(); } };
        if (typeof TextEncoder === 'undefined') {
          globalThis.TextEncoder = function TextEncoder() {};
          globalThis.TextEncoder.prototype.encode = function(str) {
            str = String(str);
            var out = [];
            for (var i = 0; i < str.length; i++) {
              var c = str.charCodeAt(i);
              if (c < 0x80) out.push(c);
              else if (c < 0x800) { out.push(0xC0 | (c >> 6), 0x80 | (c & 0x3F)); }
              else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < str.length) {
                var c2 = str.charCodeAt(++i);
                var cp = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
                out.push(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3F), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F));
              } else { out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F)); }
            }
            return new Uint8Array(out);
          };
        }
        if (typeof TextDecoder === 'undefined') {
          globalThis.TextDecoder = function TextDecoder(encoding) { this.encoding = encoding || 'utf-8'; };
          globalThis.TextDecoder.prototype.decode = function(input) {
            if (!input) return '';
            var bytes = input instanceof Uint8Array ? input : new Uint8Array(input.buffer || input);
            var out = '';
            for (var i = 0; i < bytes.length;) {
              var c = bytes[i++];
              if (c < 0x80) out += String.fromCharCode(c);
              else if (c < 0xE0) { out += String.fromCharCode(((c & 0x1F) << 6) | (bytes[i++] & 0x3F)); }
              else if (c < 0xF0) { out += String.fromCharCode(((c & 0x0F) << 12) | ((bytes[i++] & 0x3F) << 6) | (bytes[i++] & 0x3F)); }
              else {
                var cp = ((c & 0x07) << 18) | ((bytes[i++] & 0x3F) << 12) | ((bytes[i++] & 0x3F) << 6) | (bytes[i++] & 0x3F);
                cp -= 0x10000;
                out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
              }
            }
            return out;
          };
        }
        if (typeof globalThis.crypto === 'undefined') {
          globalThis.crypto = {
            getRandomValues: function(arr) {
              for (var i = 0; i < arr.length; i++) arr[i] = Math.floor(Math.random() * 256);
              return arr;
            }
          };
        }
        if (typeof globalThis.structuredClone !== 'function') {
          globalThis.structuredClone = function(x) { return JSON.parse(JSON.stringify(x)); };
        }
        """#
        ctx.evaluateScript(bootstrap)
        if let exception = ctx.exception {
            NSLog("Imbellis JSEvaluator bootstrap failed: %@", exception.toString() ?? "unknown")
        }
    }
}

/// C entry point registered with the Python bridge. Must return malloc'd UTF-8.
func imbellisJSEvaluateCallback(_ script: UnsafePointer<CChar>?, _ timeoutMs: Double) -> UnsafeMutablePointer<CChar>? {
    let source = script.map { String(cString: $0) } ?? ""
    let result = JSEvaluator.shared.evaluate(source, timeoutMs: timeoutMs)
    return strdup(result)
}

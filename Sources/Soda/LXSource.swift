import Foundation
import JavaScriptCore
import CommonCrypto

// MARK: - LX（落雪）音源
//
// 用户 2026-12-24：官方最新版 Soda 蓝本 + 整套功能，再加像
// Coda/Beans 那样的 LX 音源添加入口。LX 音源是 JS 脚本，宿主
// 提供 globalThis.lx（on/send/request/utils），脚本 inited 时
// 声明各平台 qualitys，播放兜底时以 musicUrl 动作要直链。
// 最高档优先（master 起），不降音质：只有更高档明确失败才
// 试下一档，实际档位如实回传给音质徽标。

struct LXSourceInfo: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var version: String = ""
    var author: String = ""
    var enabled: Bool = true
    var fileName: String
    /// 平台代码（wy/tx/kg/kw/mg）→ 脚本声明的 qualitys
    var qualitys: [String: [String]] = [:]
    var loadError: String? = nil
}

@MainActor
final class LXSourceStore: ObservableObject {
    static let shared = LXSourceStore()
    @Published private(set) var sources: [LXSourceInfo] = []
    private var runtimes: [String: LXRuntime] = [:]
    private var loaded = false

    private var dir: URL {
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        let d = docs.appendingPathComponent("LXSources", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: d, withIntermediateDirectories: true)
        return d
    }
    private var indexURL: URL { dir.appendingPathComponent("index.json") }

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode([LXSourceInfo].self, from: data) {
            sources = list
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(sources) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    /// 从脚本内容安装；同名覆盖。返回音源名。
    @discardableResult
    func install(script: String) throws -> String {
        loadIfNeeded()
        let meta = Self.parseHeader(script)
        let name = meta["name"] ?? "LX音源"
        let id = name
        let fileName = "\(abs(id.hashValue)).js"
        try script.write(
            to: dir.appendingPathComponent(fileName),
            atomically: true, encoding: .utf8)
        runtimes[id] = nil
        var info = LXSourceInfo(
            id: id, name: name, version: meta["version"] ?? "",
            author: meta["author"] ?? "", fileName: fileName)
        // 立即试运行，拿到 qualitys / 报错，装错当场知道。
        let runtime = LXRuntime(script: script, name: name)
        info.qualitys = runtime.qualitys
        info.loadError = runtime.loadError
        if info.qualitys.isEmpty, info.loadError == nil {
            info.loadError = "脚本没声明可用平台"
        }
        runtimes[id] = runtime
        if let i = sources.firstIndex(where: { $0.id == id }) {
            info.enabled = sources[i].enabled
            sources[i] = info
        } else {
            sources.append(info)
        }
        persist()
        return name
    }

    func install(from url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let script = String(data: data, encoding: .utf8),
              script.contains("lx") else {
            throw NSError(domain: "LX", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "下载到的不是 LX 音源脚本"])
        }
        return try install(script: script)
    }

    func setEnabled(_ on: Bool, id: String) {
        loadIfNeeded()
        if let i = sources.firstIndex(where: { $0.id == id }) {
            sources[i].enabled = on
            persist()
        }
    }

    func remove(id: String) {
        loadIfNeeded()
        if let info = sources.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(
                at: dir.appendingPathComponent(info.fileName))
        }
        runtimes[id] = nil
        sources.removeAll { $0.id == id }
        persist()
    }

    private func runtime(for info: LXSourceInfo) -> LXRuntime? {
        if let r = runtimes[info.id] { return r }
        guard let script = try? String(
            contentsOf: dir.appendingPathComponent(info.fileName),
            encoding: .utf8) else { return nil }
        let r = LXRuntime(script: script, name: info.name)
        runtimes[info.id] = r
        return r
    }

    static func lxCode(for platform: Platform) -> String? {
        switch platform {
        case .netease: return "wy"
        case .qq: return "tx"
        case .kugou: return "kg"
        case .kuwo: return "kw"
        case .migu: return "mg"
        default: return nil
        }
    }

    /// LX 解析：原生线全失败时兜底，手里只有低档时升级。
    /// `aboveRank` 只试比它更高档（128k=0…master=4），
    /// 总时长封顶 12 秒，免得逐档超时把切歌拖死。
    /// 返回 (直链, 实际档位 token)。
    func resolve(song: Song, aboveRank: Int = -1) async -> (URL, String)? {
        loadIfNeeded()
        guard let code = Self.lxCode(for: song.platform) else { return nil }
        let rawID: String
        if let (_, item) = SodaPluginRegistry.pluginItems[song.id] {
            rawID = item["id"]?.string ?? ""
        } else if song.handle.hasPrefix("plugin:") {
            rawID = song.handle.split(separator: ":", maxSplits: 2)
                .last.map(String.init) ?? song.handle
        } else {
            rawID = song.handle
        }
        guard !rawID.isEmpty else { return nil }
        var musicInfo: [String: Any] = [
            "name": song.name,
            "singer": song.artist,
            "source": code,
            "albumName": song.album,
            "img": song.cover ?? "",
            "interval": song.durationText,
            "duration": song.durationMS / 1000,
        ]
        switch code {
        case "tx":
            musicInfo["songmid"] = song.mediaMid ?? rawID
            musicInfo["id"] = song.numericID ?? rawID
        case "kg":
            musicInfo["hash"] = rawID.uppercased()
            musicInfo["id"] = rawID
        case "mg":
            musicInfo["id"] = rawID
            musicInfo["copyrightId"] = song.contentID ?? rawID
        default:
            musicInfo["id"] = rawID
            musicInfo["songmid"] = rawID
        }
        let order = ["master", "atmos_plus", "atmos", "hires",
                     "flac24bit", "flac", "320k", "128k"]
        func rank(_ quality: String) -> Int {
            switch quality {
            case "master", "atmos_plus", "atmos": return 4
            case "hires", "flac24bit": return 3
            case "flac": return 2
            case "320k": return 1
            default: return 0
            }
        }
        let deadline = Date().addingTimeInterval(12)
        for info in sources where info.enabled {
            guard let runtime = runtime(for: info) else { continue }
            let declared = runtime.qualitys[code] ?? info.qualitys[code] ?? []
            guard !declared.isEmpty else { continue }
            for quality in order
            where declared.contains(quality) && rank(quality) > aboveRank {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0.5 else { return nil }
                if let url = await runtime.musicURL(
                    source: code, quality: quality, musicInfo: musicInfo,
                    timeout: min(8, remaining)) {
                    let token: String
                    switch quality {
                    case "master", "atmos_plus", "atmos": token = "master"
                    case "hires", "flac24bit": token = "flac24bit"
                    case "flac": token = "flac"
                    case "320k": token = "320k"
                    default: token = "128k"
                    }
                    return (url, token)
                }
            }
        }
        return nil
    }

    private static func parseHeader(_ script: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in script.prefix(2000).components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("* @") || t.hasPrefix("// @") else { continue }
            let body = t.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@") else { continue }
            let parts = body.dropFirst().split(
                separator: " ", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                out[parts[0]] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return out
    }
}

// MARK: - LX 脚本运行时（一个脚本一个 JSContext，串行队列）

final class LXRuntime: @unchecked Sendable {
    private let queue = DispatchQueue(label: "lx.runtime")
    private var context: JSContext?
    private(set) var qualitys: [String: [String]] = [:]
    private(set) var loadError: String?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var timerSeq = 0

    init(script: String, name: String) {
        queue.sync { self.boot(script: script, name: name) }
    }

    private func boot(script: String, name: String) {
        guard let ctx = JSContext() else {
            loadError = "JS 引擎起不来"
            return
        }
        context = ctx
        ctx.exceptionHandler = { [weak self] _, exc in
            self?.loadError = exc?.toString() ?? "脚本错误"
        }
        // 宿主桥
        let send: @convention(block) (String, String) -> Void = { [weak self] event, json in
            guard event == "inited",
                  let data = json.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data)
                    as? [String: Any],
                  let srcs = obj["sources"] as? [String: Any] else { return }
            var q: [String: [String]] = [:]
            for (code, value) in srcs {
                if let dict = value as? [String: Any],
                   let list = dict["qualitys"] as? [String] {
                    q[code] = list
                }
            }
            self?.qualitys = q
        }
        ctx.setObject(send, forKeyedSubscript: "__lxSend" as NSString)

        let request: @convention(block) (String, String, JSValue) -> Void = { [weak self] urlText, optsJSON, callback in
            self?.performRequest(urlText: urlText, optsJSON: optsJSON,
                                 callback: callback)
        }
        ctx.setObject(request, forKeyedSubscript: "__lxRequest" as NSString)

        let md5: @convention(block) (String) -> String = { text in
            let bytes = Array(text.utf8)
            var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
            bytes.withUnsafeBufferPointer {
                _ = CC_MD5($0.baseAddress, CC_LONG(bytes.count), &digest)
            }
            return digest.map { String(format: "%02x", $0) }.joined()
        }
        ctx.setObject(md5, forKeyedSubscript: "__lxMD5" as NSString)

        let aes: @convention(block) ([NSNumber], String, [NSNumber], [NSNumber]) -> [NSNumber] = { buf, mode, key, iv in
            Self.aesEncrypt(buf: buf.map { UInt8(truncating: $0) }, mode: mode,
                            key: key.map { UInt8(truncating: $0) },
                            iv: iv.map { UInt8(truncating: $0) })
                .map { NSNumber(value: $0) }
        }
        ctx.setObject(aes, forKeyedSubscript: "__lxAES" as NSString)

        let random: @convention(block) (Int) -> [NSNumber] = { n in
            (0..<max(0, n)).map { _ in NSNumber(value: UInt8.random(in: 0...255)) }
        }
        ctx.setObject(random, forKeyedSubscript: "__lxRandom" as NSString)

        let setTimeout: @convention(block) (JSValue, Double) -> Int = { [weak self] fn, ms in
            guard let self else { return 0 }
            self.timerSeq += 1
            let id = self.timerSeq
            let work = DispatchWorkItem { [weak self] in
                self?.queue.async { fn.call(withArguments: []) }
            }
            self.timers[id] = work
            DispatchQueue.global().asyncAfter(
                deadline: .now() + max(0, ms) / 1000, execute: work)
            return id
        }
        ctx.setObject(setTimeout, forKeyedSubscript: "setTimeout" as NSString)
        let clearTimeout: @convention(block) (Int) -> Void = { [weak self] id in
            self?.timers[id]?.cancel()
            self?.timers[id] = nil
        }
        ctx.setObject(clearTimeout, forKeyedSubscript: "clearTimeout" as NSString)

        let prelude = """
        globalThis.__lxHandlers = {};
        globalThis.console = {log(){},info(){},warn(){},error(){},
          group(){},groupEnd(){},debug(){}};
        const __lxB64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        function __lxBytesToB64(bytes){let out='';for(let i=0;i<bytes.length;i+=3){
          const a=bytes[i],b=i+1<bytes.length?bytes[i+1]:0,c=i+2<bytes.length?bytes[i+2]:0;
          out+=__lxB64[a>>2]+__lxB64[((a&3)<<4)|(b>>4)]
            +(i+1<bytes.length?__lxB64[((b&15)<<2)|(c>>6)]:'=')
            +(i+2<bytes.length?__lxB64[c&63]:'=');}return out;}
        function __lxB64ToBytes(s){s=String(s).replace(/[^A-Za-z0-9+/=]/g,'');
          const out=[];for(let i=0;i<s.length;i+=4){const a=__lxB64.indexOf(s[i]),
          b=__lxB64.indexOf(s[i+1]),c=s[i+2]==='='?-1:__lxB64.indexOf(s[i+2]),
          d=s[i+3]==='='?-1:__lxB64.indexOf(s[i+3]);
          out.push((a<<2)|(b>>4));if(c>=0)out.push(((b&15)<<4)|(c>>2));
          if(d>=0)out.push(((c&3)<<6)|d);}return out;}
        function __lxUtf8Bytes(s){const out=[];for(const ch of String(s)){
          const cp=ch.codePointAt(0);
          if(cp<128)out.push(cp);
          else if(cp<2048)out.push(192|(cp>>6),128|(cp&63));
          else if(cp<65536)out.push(224|(cp>>12),128|((cp>>6)&63),128|(cp&63));
          else out.push(240|(cp>>18),128|((cp>>12)&63),128|((cp>>6)&63),128|(cp&63));}
          return out;}
        function __lxBytesToUtf8(bytes){let out='';let i=0;while(i<bytes.length){
          const a=bytes[i];let cp=0,len=1;
          if(a<128){cp=a;len=1;}else if(a<224){cp=a&31;len=2;}
          else if(a<240){cp=a&15;len=3;}else{cp=a&7;len=4;}
          for(let j=1;j<len&&i+j<bytes.length;j++)cp=(cp<<6)|(bytes[i+j]&63);
          out+=String.fromCodePoint(cp);i+=len;}return out;}
        function __lxToBytes(data,enc){
          if(Array.isArray(data))return data.map(x=>x&255);
          if(data&&typeof data==='object'&&typeof data.length==='number')
            return Array.from(data).map(x=>x&255);
          const s=String(data??'');
          if(enc==='base64')return __lxB64ToBytes(s);
          if(enc==='hex'){const out=[];for(let i=0;i+1<s.length;i+=2)
            out.push(parseInt(s.substr(i,2),16));return out;}
          return __lxUtf8Bytes(s);}
        globalThis.lx = {
          EVENT_NAMES:{inited:'inited',request:'request',updateAlert:'updateAlert'},
          env:'mobile', version:'2.0.0',
          currentScriptInfo:{name:\(Self.jsString(name))},
          on:(name,fn)=>{globalThis.__lxHandlers[name]=fn;},
          send:(name,data)=>__lxSend(name,JSON.stringify(data||{})),
          request:(url,opts,cb)=>__lxRequest(String(url),
            JSON.stringify(opts||{}),cb),
          utils:{
            crypto:{
              md5:s=>__lxMD5(String(s)),
              aesEncrypt:(buf,mode,key,iv)=>__lxAES(__lxToBytes(buf),
                String(mode),__lxToBytes(key),__lxToBytes(iv||[])),
              rsaEncrypt:()=>{throw new Error('rsaEncrypt 不支持');},
              randomBytes:n=>__lxRandom(n|0),
            },
            buffer:{
              from:(data,enc)=>__lxToBytes(data,enc),
              bufToString:(buf,enc)=>{
                const bytes=__lxToBytes(buf);
                if(enc==='base64')return __lxBytesToB64(bytes);
                if(enc==='hex')return bytes.map(
                  b=>b.toString(16).padStart(2,'0')).join('');
                return __lxBytesToUtf8(bytes);},
            },
            zlib:{inflate:()=>{throw new Error('zlib 不支持');},
                  deflate:()=>{throw new Error('zlib 不支持');}},
          },
        };
        """
        ctx.evaluateScript(prelude)
        ctx.evaluateScript(script)
        if qualitys.isEmpty, loadError == nil {
            loadError = "脚本没声明可用平台（inited）"
        }
    }

    private static func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(text.dropFirst().dropLast())
    }

    private static func aesEncrypt(
        buf: [UInt8], mode: String, key: [UInt8], iv: [UInt8]
    ) -> [UInt8] {
        let lower = mode.lowercased()
        let options: CCOptions = lower.contains("ecb")
            ? CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding)
            : CCOptions(kCCOptionPKCS7Padding)
        var out = [UInt8](repeating: 0, count: buf.count + kCCBlockSizeAES128)
        var moved = 0
        let status = key.withUnsafeBufferPointer { k in
            iv.withUnsafeBufferPointer { v in
                buf.withUnsafeBufferPointer { b in
                    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                            options, k.baseAddress, key.count,
                            lower.contains("ecb") ? nil : v.baseAddress,
                            b.baseAddress, buf.count,
                            &out, out.count, &moved)
                }
            }
        }
        guard status == kCCSuccess else { return [] }
        return Array(out.prefix(moved))
    }

    private func performRequest(urlText: String, optsJSON: String,
                                callback: JSValue) {
        guard let url = URL(string: urlText) else {
            queue.async { callback.call(withArguments: ["bad url", NSNull()]) }
            return
        }
        let opts = (try? JSONSerialization.jsonObject(
            with: Data(optsJSON.utf8))) as? [String: Any] ?? [:]
        var req = URLRequest(url: url)
        req.httpMethod = (opts["method"] as? String)?.uppercased() ?? "GET"
        req.timeoutInterval = 20
        if let headers = opts["headers"] as? [String: Any] {
            for (k, v) in headers { req.setValue("\(v)", forHTTPHeaderField: k) }
        }
        if let body = opts["body"] {
            if let text = body as? String {
                req.httpBody = Data(text.utf8)
            } else if let data = try? JSONSerialization.data(
                withJSONObject: body) {
                req.httpBody = data
                if req.value(forHTTPHeaderField: "Content-Type") == nil {
                    req.setValue("application/json",
                                 forHTTPHeaderField: "Content-Type")
                }
            }
        }
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            guard let self else { return }
            self.queue.async {
                if let error {
                    callback.call(withArguments: [
                        error.localizedDescription, NSNull()])
                    return
                }
                let http = resp as? HTTPURLResponse
                var bodyValue: Any = ""
                if let data, !data.isEmpty {
                    if let json = try? JSONSerialization.jsonObject(with: data) {
                        bodyValue = json
                    } else {
                        bodyValue = String(data: data, encoding: .utf8) ?? ""
                    }
                }
                let payload: [String: Any] = [
                    "statusCode": http?.statusCode ?? 0,
                    "headers": http?.allHeaderFields.reduce(
                        into: [String: String]()) {
                            $0["\($1.key)"] = "\($1.value)"
                        } ?? [:],
                    "body": bodyValue,
                ]
                callback.call(withArguments: [NSNull(), payload])
            }
        }.resume()
    }

    /// 调脚本 request 动作要 musicUrl；超时/失败返回 nil。
    func musicURL(source: String, quality: String,
                  musicInfo: [String: Any],
                  timeout: Double = 8) async -> URL? {
        await withCheckedContinuation { continuation in
            var done = false
            let finish: (URL?) -> Void = { url in
                if !done { done = true; continuation.resume(returning: url) }
            }
            queue.async { [weak self] in
                guard let self, let ctx = self.context,
                      let handler = ctx.objectForKeyedSubscript("__lxHandlers")?
                        .objectForKeyedSubscript("request"),
                      !handler.isUndefined else {
                    finish(nil)
                    return
                }
                let payload: [String: Any] = [
                    "source": source,
                    "action": "musicUrl",
                    "info": ["type": quality, "musicInfo": musicInfo],
                ]
                guard let result = handler.call(withArguments: [payload]),
                      !result.isUndefined, !result.isNull else {
                    finish(nil)
                    return
                }
                // 直接返回字符串 / {url}
                if result.isString {
                    finish(URL(string: result.toString()))
                    return
                }
                if let urlText = result.objectForKeyedSubscript("url")?
                    .toString(), urlText.hasPrefix("http") {
                    finish(URL(string: urlText))
                    return
                }
                // Promise
                let onOK: @convention(block) (JSValue) -> Void = { value in
                    if value.isString {
                        finish(URL(string: value.toString()))
                    } else if let text = value.objectForKeyedSubscript("url")?
                        .toString() {
                        finish(URL(string: text))
                    } else {
                        finish(nil)
                    }
                }
                let onFail: @convention(block) (JSValue) -> Void = { _ in
                    finish(nil)
                }
                result.invokeMethod("then", withArguments: [
                    unsafeBitCast(onOK, to: AnyObject.self)])
                result.invokeMethod("catch", withArguments: [
                    unsafeBitCast(onFail, to: AnyObject.self)])
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    finish(nil)
                }
            }
        }
    }
}

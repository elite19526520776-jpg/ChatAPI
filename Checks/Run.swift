import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main struct Run {
    static func main() throws {
        var checks = 0
        func check(_ value: Bool, _ title: String) {
            precondition(value, "Failed: " + title)
            checks += 1
        }
        // Verify edit request structure without creating a network task.
        do {
            var service = MediaService.start(.image)
            service.enabled = true
            service.endpoint = "https://pictures.example.org/v1/images/generations"
            service.model = "image-model"
            let edit = try service.editingService()
            check(edit.endpoint == "https://pictures.example.org/v1/images/edits","default edit route")
            let req = try edit.maskedRequest(key:"example",input:Data([4]),mask:Data([8]),instruction:"蓝色")
            let body = String(decoding:req.httpBody ?? Data(),as:UTF8.self)
            check(body.contains("name=\"mask\"") && body.contains("name=\"image\"") &&
                body.contains("蓝色") && req.httpMethod == "POST","masked editing request")
            service.editEndpoint = "https://different.example.org/edits"
            check((try? service.editingService()) == nil,"separate host denied")
            service.editEndpoint = "https://pictures.example.org/edit"
            service.editModel = "editor"
            check(try service.editingService().model == "editor","separate edit model")
        }
        // Offline media routing fixtures. These only construct and parse data.
        do {
            var settings = MediaSettings()
            settings.image.enabled = true
            settings.image.model = "sample-image"
            settings.image.endpoint = "https://pictures.example.org/v1/images/generations"
            settings.video.enabled = true
            settings.video.model = "sample-video"
            settings.video.endpoint = "https://movies.example.org/v1/videos"
            let msg = Turn(user:true,text:"生成一段海浪视频")
            for style in APIStyle.allCases {
                let model = Profile(root:"https://example.org/v1",model:"chat",style:style)
                let req = try MediaRouter.request(profile:model,key:"",settings:settings,turns:[msg])
                let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! Wire.Object
                check((body["tools"] as? [Wire.Object])?.count == 2 && body["stream"] as? Bool == false,"media routing fixtures")
                check(!String(decoding:req.httpBody!,as:UTF8.self).contains("movies.example.org"),"private endpoint")
                let packet: String
                switch style {
                case .chat: packet = #"{"choices":[{"message":{"tool_calls":[{"function":{"name":"generate_video","arguments":"{\"prompt\":\"sea\"}"}}]}}]}"#
                case .responses: packet = #"{"output":[{"type":"function_call","name":"generate_video","arguments":"{\"prompt\":\"sea\"}"}]}"#
                case .messages: packet = #"{"content":[{"type":"tool_use","name":"generate_video","input":{"prompt":"sea"}}]}"#
                }
                let result = try MediaRouter.parse(Data(packet.utf8),style:style,settings:settings)
                check(result?.kind == .video && result?.prompt == "sea","main model tool selection")
                var disabled = settings
                disabled.video.enabled = false
                check((try? MediaRouter.parse(Data(packet.utf8),style:style,settings:disabled)) == nil,"disabled tool")
            }
            settings.routing = .json
            let reply = Data(#"{"choices":[{"message":{"content":"{\"tool\":\"generate_image\",\"prompt\":\"moon\"}"}}]}"#.utf8)
            check(try MediaRouter.parse(reply,style:.chat,settings:settings)?.kind == .image,"json compatibility")
            let img = try settings.image.request(kind:.image,key:"example",prompt:"a quote \"雪\"")
            check(img.value(forHTTPHeaderField:"Authorization") == "Bearer example","media auth")
            let vid = try settings.video.request(kind:.video,key:"example",prompt:"rain")
            check(vid.value(forHTTPHeaderField:"Content-Type")?.contains("multipart/form-data") == true,"video form")
            check(try settings.video.jobURL("task-2",content:true).path == "/v1/videos/task-2/content","video download")
            settings.video.statusURL = "https://different.example.org/jobs/{id}"
            check((try? settings.video.jobURL("task-2",content:false)) == nil,"same origin")
            check((try? settings.image.jobURL("../x",content:false)) == nil,"invalid identifier")
            if case .waiting("abc",42) = try MediaResponse.parse(Data(#"{"id":"abc","status":"in_progress","progress":42}"#.utf8),kind:.video) {
                check(true,"poll video")
            } else { check(false,"poll video") }
            if case .ready("abc") = try MediaResponse.parse(Data(#"{"status":"completed"}"#.utf8),kind:.video,job:"abc") {
                check(true,"video content route")
            } else { check(false,"video content route") }
            if case .link(let url) = try MediaResponse.parse(Data(#"{"data":[{"url":"https://cdn.example.org/image.png"}]}"#.utf8),kind:.image) {
                check(url.host == "cdn.example.org","image url")
            } else { check(false,"image url") }
            let old = try JSONDecoder().decode(Library.self,from:JSONEncoder().encode(Library()))
            check(old.media == nil && MediaSettings().enabled.isEmpty,"migration defaults")
        }
        // Keep thumbnails and explicit activation independent of automatic presentation.
        for ext in ReplyFile.pictures.union(["svg"]) {
            let file = ReplyFile(name:"photo." + ext.uppercased(),data:Data([1]))
            check(file.isPicture && !file.shouldAutoOpen,"tap-only pictures")
        }
        check(ReplyFile(name:"image.png",data:Data([1])).canAutoPreview,"inline thumbnail eligibility")
        check(ReplyFile(name:"film.mp4",data:Data([1])).shouldAutoOpen,"video preview unchanged")
        check(!ReplyFile(name:"report.pdf").shouldAutoOpen,"no automatic external download")
        var p = Profile(root:"https://example.org/proxy/v1/chat/completions/",model:"my-model")
        let photo = PayloadFile(name:"image.jpg",jpeg:Data([1,2,3]))
        let file = PayloadFile(name:"日志.txt",text:"中文文本")
        let msg = Turn(user:true,text:"你好",files:[photo,file])
        check(try p.endpoint(models:true).absoluteString == "https://example.org/proxy/v1/models","models URL")
        for style in APIStyle.allCases {
            p.style = style
            let req = try Wire.request(p,key:"test-placeholder",turns:[msg],persona:"普通助手")
            let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! Wire.Object
            let messages = (body["input"] ?? body["messages"]) as! [Wire.Object]
            let blocks = messages.last!["content"] as! [Wire.Object]
            check(req.url!.absoluteString == "https://example.org/proxy/v1/" + style.path,"path")
            check(req.value(forHTTPHeaderField: style == .messages ? "x-api-key" : "Authorization") != nil,"key")
            check((blocks.first!["text"] as! String).contains("中文文本"),"UTF8 file")
            check(blocks.count == 2 && body["temperature"] == nil,"image + omit temperature")
            check(body["model"] as! String == p.model,"model")
            check(!String(decoding:req.httpBody!,as: UTF8.self).contains("test-placeholder"),"header only")
        }
        for address in ["http://example.org","https://user:pass@example.org","https://example.org/v1?k=x","bad"] {
            p.root = address
            check((try? p.endpoint()) == nil,"reject unsafe root")
        }
        func play(_ records: [String], end: Bool = true) throws -> String {
            var r = EventReader()
            var out = ""
            for record in records { out += try r.read(record) }
            out += try r.finish()
            check(r.cutShort == !end, "end of stream")
            return out
        }
        let a = #"data: {"choices":[{"delta":{"content":"你"}}]}"#
        let b = #"data: {"choices":[{"delta":{"content":"好"}}]}"#
        check(try play([": ping","",a,"",b,"","data: [DONE]",""]) == "你好","SSE")
        check(try play([a,b,"data: [DONE]"]) == "你好","no separator")
        check(try play([a,""], end:false) == "你","incomplete stream")
        check(try play([#"data: {"type":"response.output_text.delta","delta":"一"}"#,"",#"data: {"type":"response.completed"}"#]) == "一","responses stream")
        check(try play([#"event: content_block_delta"#,#"data: {"type":"content_block_delta","delta":{"text":"二"}}"#,"",#"data: {"type":"message_stop"}"#]) == "二","messages stream")
        check(try play([#"{"choices":[{"message":{"content":"三"}}]}"#]) == "三","chat JSON")
        check(try play([#"{"output":[{"content":[{"text":"四"}]}]}"#]) == "四","responses JSON")
        check(try play([#"{"content":[{"text":"五"}]}"#]) == "五","messages JSON")
        let list = try Wire.modelList(Data(#"{"data":[{"id":"b"},{"id":"a"},{"id":"a"}]}"#.utf8))
        check(list == ["a","b"],"models")
        check((try? Wire.decode(Data(#"{"error":{"message":"bad"}}"#.utf8))) == nil,"server error")
        let chat = ThreadItem(title:"private", turns:[msg],locked:true)
        check(!chat.matches("你好") && !chat.matches("private"),"lock search")
        let data = try JSONEncoder().encode(Library(history:[chat]))
        let item = try JSONDecoder().decode(Library.self,from:data).history[0]
        check(item.turns == [msg] && item.locked,"save and restore")
        var config = Profile(root:"https://example.org/v1",model:"test")
        config.stream = false
        config.effort = .high
        config.prompt = "系统"
        let history = [msg,Turn(user:false,text:"第一轮"),Turn(user:true,text:"继续")]
        let req = try Wire.request(config,key:"",turns:history)
        let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! Wire.Object
        check(req.value(forHTTPHeaderField:"Authorization") == nil,"optional key")
        check(body["stream"] as? Bool == false,"non-streaming option")
        check(body["reasoning_effort"] as? String == "high","effort")
        let roles = (body["messages"] as! [Wire.Object]).compactMap { $0["role"] as? String }
        check(roles == ["system","user","assistant","user"],"history order")
        check((try? Wire.request(config,key:"word\nword",turns:history)) == nil,"invalid header")
        config.style = .responses
        let second = try Wire.request(config,key:"",turns:history)
        let rest = try JSONSerialization.jsonObject(with:second.httpBody!) as! Wire.Object
        check(rest["store"] as? Bool == false && rest["instructions"] as? String == "系统","responses options")
        var astra = Profile(root:"https://example.org/v1",model:Profile.astra,style:.responses)
        check(astra.visualEnabled && astra.efforts.contains(.max),"Astra defaults")
        do {
            check(astra.selectorName == "GPT-6.3 Astra" && astra.selectorShortName == "6.3 Astra","selector names")
            var named = astra
            named.alias = "我的模型"
            check(named.selectorName == named.alias && named.selectorShortName == named.alias,"keep custom alias")
            var names = Library(models:[astra,config],selected:config.id)
            try names.renameModel(id:astra.id,to:"  写作助手 🌙  ")
            let savedNames = try JSONDecoder().decode(Library.self,from:JSONEncoder().encode(names))
            let renamed = savedNames.models[0]
            check(renamed.selectorShortName == "写作助手 🌙" && renamed.selectorName == renamed.label,"custom name round trip")
            check(savedNames.selected == config.id && savedNames.models[1] == config,"rename leaves selection and peers alone")
            var expected = astra
            expected.alias = "写作助手 🌙"
            check(renamed == expected,"only alias changes")
            let request = try Wire.request(renamed,key:"",turns:[msg])
            let payload = try JSONSerialization.jsonObject(with:request.httpBody!) as! Wire.Object
            check(payload["model"] as? String == astra.model && !String(decoding:request.httpBody!,as:UTF8.self).contains(renamed.alias),"send original ID")
            try names.renameModel(id:astra.id,to:"  ")
            check(names.models[0] == astra && names.models[0].selectorShortName == "6.3 Astra","clear alias restores original name")
            check((try? names.renameModel(id:UUID(),to:"unknown")) == nil && names.models[0] == astra,"reject missing profile")
            let levels = astra.efforts.filter(\.isFixed)
            check(levels.map(\.title) == ["轻度","中","高","极高","最高"],"Responses slider labels")
            named.style = .chat
            check(named.efforts.filter(\.isFixed) == [.low,.medium,.high,.xhigh],"Chat native levels")
            check(config.efforts.filter(\.isFixed) == [.low,.medium,.high],"generic native levels")
            named.style = .messages
            check(named.efforts.filter(\.isFixed).isEmpty,"Messages omits native efforts")
            var library = Library(models:[astra,config])
            check(library.selected == nil && library.active?.id == astra.id,"default uses first profile")
            library.selected = config.id
            check(library.active?.id == config.id,"explicit profile")
            let mode = AgentMode(selection:["xlsx"],effort:.max)
            check(mode.effort == .max && mode.pinned.map(\.id) == ["xlsx"],"manual depth keeps skills")
            check(Effort.dial == levels,"five stable choices")
            check(Effort.dialValue(-1) == .max && Effort.dialValue(5) == .low,"both seams wrap")
            check(Effort.dialOffset(index:0,position:4) == 1,"forward shortest step")
            check(Effort.dialOffset(index:4,position:0) == -1,"reverse shortest step")
            for step in -15...15 {
                let index = Effort.dialIndex(Effort.dialValue(step))
                check(Effort.dialOffset(index:index,position:CGFloat(step)) == 0,"center after full turns")
            }
            for style in APIStyle.allCases {
                var custom = config
                custom.style = style
                custom.effort = .max
                let fixed = AgentRequest(mode:mode,model:custom,turns:[msg])!
                let chosen = fixed.resolve(nil)
                check(!fixed.needsDecision && !chosen.usedParameter && chosen.depth == .max,"guided manual agent")
                let guided = try Wire.request(custom,key:"",turns:[msg])
                let payload = try JSONSerialization.jsonObject(with:guided.httpBody!) as! Wire.Object
                check(payload["reasoning_effort"] == nil && payload["reasoning"] == nil,"omit unsupported level")
                check(!custom.effortGuidance.isEmpty && String(decoding:guided.httpBody!,as:UTF8.self).contains(custom.effortGuidance),"guided plain chat")
            }
        }
        astra.webSearch = true
        astra.imageGeneration = true
        astra.effort = .max
        let multimedia = try Wire.request(astra,key:"",turns:history)
        let options = try JSONSerialization.jsonObject(with:multimedia.httpBody!) as! Wire.Object
        let tools = (options["tools"] as! [[String:String]]).compactMap { $0["type"] }
        check(tools == ["web_search","image_generation"],"both tools")
        check((options["reasoning"] as? [String:String])?["effort"] == "max","Astra effort")
        astra.style = .chat
        check(astra.efforts.contains(.xhigh) && !astra.efforts.contains(.max),"Chat reasoning options")
        let beginPlot = #"data: {"type":"response.output_text.delta","output_index":1,"delta":"~~~mermaid\ngraph TD\nA-->B"}"#
        let endPlot = #"data: {"type":"response.output_text.done","output_index":1,"text":"~~~mermaid\ngraph TD\nA-->B\n~~~"}"#
        let whole = #"data: {"type":"response.output_item.done","output_index":1,"item":{"type":"message","content":[{"type":"output_text","text":"~~~mermaid\ngraph TD\nA-->B\n~~~"}]}}"#
        let complete = #"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"~~~mermaid\ngraph TD\nA-->B\n~~~"}]}]}}"#
        let expectedPlot = "~~~mermaid\ngraph TD\nA-->B\n~~~"
        check(try play([beginPlot,endPlot,endPlot,whole,complete]) == expectedPlot,"one complete diagram")
        check(try play([beginPlot,complete]) == expectedPlot,"snapshot closes diagram")
        check(try play([whole,"data: [DONE]"]) == expectedPlot,"item only")
        let extra = #"data: {"type":"response.output_item.done","output_index":2,"item":{"type":"message","content":[{"type":"output_text","text":"说明"}]}}"#
        check(try play([whole,extra,"data: [DONE]"]) == expectedPlot + "\n\n说明","separate output items")
        var pictures = EventReader()
        _ = try pictures.read(#"data: {"type":"response.output_item.done","item":{"type":"image_generation_call","result":"AQID"}}"#)
        let received = pictures.packet("")
        check(received.images == [Data([1,2,3])] && pictures.hasImages,"image-only result")
        let outputTurn = Turn(user:false,text:"",generatedImages:received.images)
        let oldTurn = try JSONDecoder().decode(Turn.self,from:JSONEncoder().encode(msg))
        check(oldTurn.generatedImages == nil,"archive without output media")
        check(try JSONDecoder().decode(Turn.self,from:JSONEncoder().encode(outputTurn)) == outputTurn,"output archive")
        let nextCall = try Wire.request(astra,key:"",turns:[outputTurn,Turn(user:true,text:"继续")])
        check(!String(decoding:nextCall.httpBody!,as:UTF8.self).contains("AQID"),"do not re-upload generated bytes")
        var docs = ReplyFiles()
        let displayed = docs.extract(from:"请查收。\n~~~~file 报告.md\n# 结果\n~~~swift\nlet x = 0\n~~~\n~~~~")
        check(displayed == "请查收。" && docs.items.count == 1,"named file extraction")
        check(docs.items[0].data == Data("# 结果\n~~~swift\nlet x = 0\n~~~".utf8),"nested fences kept")
        let unfinished = "~~~file data.csv\nx,y\n1,2"
        check(docs.extract(from:unfinished) == unfinished && docs.items.count == 1,"unclosed file stays visible")
        let sampleCode = "~~~md\n[下载](https://example.org/1.pdf)\n~~~"
        check(docs.extract(from:sampleCode) == sampleCode && docs.items.count == 1,"link in example ignored")
        let inlineFile = try Wire.decode(Data(#"{"choices":[{"message":{"content":[{"type":"file","file":{"filename":"a.csv","file_data":"data:text/csv;base64,YSxi"}}]}}]}"#.utf8))
        check(inlineFile.files.first?.data == Data("a,b".utf8),"inline file")
        let unnamed = ReplyFiles.collect(["type":"file","file_data":"data:text/csv;base64,YSxi"])
        check(unnamed.first?.name == "文件.csv" && unnamed.first?.canAutoPreview == true,"infer extension for inline data")
        let nestedURL = ReplyFiles.collect(["type":"file_url","file_url":["url":"https://example.org/a.docx"]])
        check(nestedURL.first?.name == "a.docx" && nestedURL.first?.canAutoPreview == false,"manual external preview only")
        let plain = PayloadFile(name:"README",text:"text")
        check(plain.preview.isText && plain.preview.name == "README","extensionless text upload")
        var fileStream = EventReader()
        let ref = #"data: {"type":"response.output_text.annotation.added","annotation":{"type":"container_file_citation","container_id":"cntr_1","file_id":"cfile_2","filename":"report.pdf"}}"#
        _ = try fileStream.read(ref)
        _ = try fileStream.read(ref)
        _ = try fileStream.read(#"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"","annotations":[{"type":"container_file_citation","container_id":"cntr_1","file_id":"cfile_2","filename":"report.pdf"}]}]}]}}"#)
        check(fileStream.files.items.count == 1,"merge file annotations")
        var remote = fileStream.files.items[0]
        astra.style = .responses
        astra.fileGeneration = true
        let download = try remote.request(profile:astra,key:"placeholder")
        check(download.url?.absoluteString == "https://example.org/v1/containers/cntr_1/files/cfile_2/content","provider file URL")
        remote.fileID = "../other"
        check((try? remote.request(profile:astra,key:"")) == nil,"invalid file ID")
        check(ReplyFile.safeName("../../附件.pdf") == "附件.pdf","safe filename")
        var references = fileStream.files
        _ = references.extract(from:"[预览报告](sandbox:/mnt/data/report.pdf)")
        check(references.items.count == 1,"no duplicate sandbox link")
        _ = references.extract(from:"[文件](https://example.net/result.docx)")
        check(references.items.last?.link?.host == "example.net" && references.items.last?.fileID == nil,"external URL is opt-in")
        let outputDoc = Turn(user:false,text:"",outputFiles:docs.items)
        check(try JSONDecoder().decode(Turn.self,from:JSONEncoder().encode(outputDoc)) == outputDoc,"file archive")
        let inputDoc = Turn(user:true,text:"读取文件",files:[PayloadFile(name:"报告.pdf",document:Data("%PDF-".utf8))])
        let docRequest = try Wire.request(astra,key:"",turns:[outputDoc,inputDoc])
        let docBody = try JSONSerialization.jsonObject(with:docRequest.httpBody!) as! Wire.Object
        let docItems = docBody["input"] as! [Wire.Object]
        check(docItems.count == 1 && (docItems.first?["content"] as? [Wire.Object])?.last?["type"] as? String == "input_file","input only")
        check((docBody["tools"] as? [Wire.Object])?.last?["type"] as? String == "code_interpreter","file generator")

        let catalog = AgentSkill.catalog
        check(catalog.count == 10 && Set(catalog.map(\.id)).count == 10,"unique mobile skills")
        var pinned = AgentMode(effort:.medium)
        for skill in catalog.prefix(4) { pinned.toggle(skill) }
        check(pinned.selection == catalog.prefix(3).map(\.id),"pin three skills at most")
        pinned.toggle(catalog[1])
        check(pinned.selection == ["research","to-spec"],"tap to remove one skill")
        var agentModel = astra
        agentModel.effort = .standard
        agentModel.prompt = "原始自定义指令"
        agentModel.reasoningSummary = true
        check(AgentRequest(mode:nil,model:agentModel,turns:[msg]) == nil,"plain chat skips classification")
        let autoTask = AgentRequest(mode:AgentMode(),model:agentModel,turns:[msg])!
        check(autoTask.needsDecision && autoTask.chooseSkills,"one shared decision")
        let outcome = autoTask.resolve(#"{"skills":["research","xlsx","research"],"effort":"max"}"#)
        check(outcome.skillIDs == ["research","xlsx"] && !outcome.localFallback,"ordered unique skills")
        check(outcome.automaticDepth && outcome.depth == .max && outcome.usedParameter,"Astra Responses automatic depth")
        check(outcome.instructions(profile:agentModel).contains("表格分析"),"workflow added")
        let manualTask = AgentRequest(mode:pinned,model:agentModel,turns:[msg])!
        let manual = manualTask.resolve(#"{"skills":["xlsx"],"effort":"low"}"#)
        check(!manualTask.needsDecision && manual.manualSkills && manual.skillIDs == pinned.selection && manual.depth == .medium,"fixed choices skip planner")
        let malformed = AgentRequest(mode:AgentMode(),model:agentModel,turns:[inputDoc])!.resolve("invalid")
        check(malformed.localFallback && malformed.skillIDs == ["pdf"] && malformed.depth == .standard,"file extension fallback")
        let unknown = autoTask.resolve(#"{"skills":["unlisted"],"effort":"auto"}"#)
        check(unknown.localFallback && unknown.skillIDs.isEmpty && !unknown.usedParameter,"allow listed skills only")

        let memoryReceipt = Turn(user:false,text:"记忆条目",memoryID:UUID())
        let scoped = AgentRequest(mode:AgentMode(),model:agentModel,turns:[memoryReceipt,msg])!
        let classification = try Wire.request(scoped.planner,key:"",turns:[Turn(user:true,text:scoped.excerpt)])
        let decisionBody = try JSONSerialization.jsonObject(with:classification.httpBody!) as! Wire.Object
        let decisionText = String(decoding:classification.httpBody!,as:UTF8.self)
        check(decisionBody["tools"] == nil && decisionBody["reasoning"] == nil,"no planning tools or summary")
        check(!["中文文本","日志.txt","image.jpg","记忆条目","原始自定义指令","AQID"].contains(where:decisionText.contains),"restricted planning input")
        agentModel.style = .chat
        agentModel.effort = .automatic
        let depthOnly = AgentRequest(mode:nil,model:agentModel,turns:[msg])!
        let chatChoice = depthOnly.resolve(#"{"skills":["pdf"],"effort":"max"}"#)
        check(!depthOnly.chooseSkills && chatChoice.skillIDs.isEmpty && chatChoice.depth == .xhigh,"Chat depth ceiling")
        agentModel.reasoningSummary = false
        for style in APIStyle.allCases {
            agentModel.style = style
            let automatic = try Wire.request(agentModel,key:"",turns:[msg])
            let automaticBody = try JSONSerialization.jsonObject(with:automatic.httpBody!) as! Wire.Object
            check(automaticBody["reasoning_effort"] == nil && automaticBody["reasoning"] == nil,"no automatic parameter on the wire")
        }
        agentModel.style = .messages
        let messageChoice = AgentRequest(mode:AgentMode(),model:agentModel,turns:[msg])!.resolve(#"{"skills":[],"effort":"high"}"#)
        check(!messageChoice.usedParameter && messageChoice.automaticDepth,"Messages prompt guidance")
        agentModel.style = .chat
        agentModel.model = "custom-model"
        let thirdParty = AgentRequest(mode:nil,model:agentModel,turns:[msg])!.resolve(#"{"effort":"high"}"#)
        check(thirdParty.depth == .high && !thirdParty.usedParameter,"unknown provider prompt guidance")

        let legacy = Library(history:[ThreadItem(turns:[msg],deer:true)],persona:"已停用的旧角色")
        let restoredLegacy = try JSONDecoder().decode(Library.self,from:JSONEncoder().encode(legacy))
        let legacyThread = restoredLegacy.history[0]
        check(legacyThread.agent == nil && legacyThread.deer == true && legacyThread.turns == [msg],"read pre-Agent archive")
        check(restoredLegacy.instructions(for:legacyThread,temporary:false).isEmpty,"legacy persona stays inactive")
        let savedThread = ThreadItem(turns:[msg,Turn(user:false,text:"结果",agentRun:manual)],agent:pinned)
        let agentHistory = try JSONDecoder().decode(ThreadItem.self,from:JSONEncoder().encode(savedThread))
        check(agentHistory.agent == pinned && agentHistory.turns.last?.agentRun == manual,"restore skills and receipt")

        let finish = #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#
        check(try play([a,finish]) == "你","stop without explicit end")
        check(try play([#"data: {"choices":"#,#"data: [{"delta":{"content":"分行内容"}}]}"#,"","data: [DONE]"]) == "分行内容","multi-line data")
        for code in [301,401,403,404,422,429,500] {
            let response = HTTPURLResponse(url:req.url!,statusCode:code,httpVersion:nil,headerFields:nil)!
            do { try Wire.validate(response); check(false,"invalid status") }
            catch { check(error is AppError,"handled status \(code)") }
        }
        print("PASS · \(checks) checks")
    }
}

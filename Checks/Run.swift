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
        var p = Profile(root:"https://example.org/proxy/v1/chat/completions/",model:"my-model")
        let photo = PayloadFile(name:"image.jpg",jpeg:Data([1,2,3]))
        let file = PayloadFile(name:"日志.txt",text:"中文文本")
        let msg = Turn(user:true,text:"你好",files:[photo,file])
        check(try p.endpoint(models:true).absoluteString == "https://example.org/proxy/v1/models","models URL")
        for style in APIStyle.allCases {
            p.style = style
            let req = try Wire.request(p,key:"test-placeholder",turns:[msg],persona:"小鹿")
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

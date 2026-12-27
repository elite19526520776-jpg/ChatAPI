import SwiftUI

private extension AgentSkill {
    var accent: Color {
        switch id {
        case "research","docx": return .blue
        case "pptx","to-spec": return .orange
        case "pdf": return .red
        case "frontend-design","grill-me": return .indigo
        case "xlsx": return .green
        default: return .teal
        }
    }
}

private struct SkillIcon: View {
    let skill: AgentSkill
    var body: some View {
        Image(systemName:skill.symbol)
            .font(.system(size:17,weight:.semibold))
            .foregroundStyle(skill.accent)
            .frame(width:36,height:36)
            .background(skill.accent.opacity(0.12),in:RoundedRectangle(cornerRadius:11,style:.continuous))
            .accessibilityHidden(true)
    }
}

struct AgentHome: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.dynamicTypeSize) private var size
    let mode: AgentMode
    let expanded: Bool
    let fill: (String) -> Void

    private var column: [GridItem] {
        Array(repeating:GridItem(.flexible(),spacing:12),count:size.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                VStack(alignment:.leading,spacing:7) {
                    Text("今天要完成什么？").font(.title2.bold())
                    Text(mode.pinned.isEmpty ? "直接交给 Agent，或点选最多 3 项技能。" : "已固定 " + mode.pinned.map(\.title).joined(separator:"、"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if mode.pinned.isEmpty || state.model.map({ mode.preference(for:$0) == .automatic }) != false {
                        Text("自动选择每轮多请求一次模型，可能计费。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.top,expanded ? 0 : 14)
                if mode.pinned.count == 1,let skill = mode.pinned.first,!expanded,!state.writingMemory {
                    Button { fill(skill.example) } label: {
                        VStack(alignment:.leading,spacing:9) {
                            HStack {
                                Label("试试这个任务",systemImage:"sparkles").font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName:"arrow.down.left").font(.subheadline)
                            }.foregroundStyle(.indigo)
                            Text(skill.example.trimmed).font(.callout).lineSpacing(3)
                        }
                        .frame(maxWidth:.infinity,alignment:.leading).padding(16).contentShape(Rectangle())
                    }.buttonStyle(.plain).frost(21,interactive:true)
                }
                HStack {
                    Text("技能").font(.headline)
                    Text("\(AgentSkill.catalog.count)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button { state.show(.skills) } label: {
                        HStack(spacing:5) {
                            Text("搜索和多选")
                            Image(systemName:"chevron.right").font(.caption.bold())
                        }.font(.subheadline).frame(minHeight:44)
                    }
                }
                LazyVGrid(columns:column,spacing:12) {
                    ForEach(AgentSkill.catalog) { skill in
                        let active = mode.selection.contains(skill.id)
                        Button {
                            var update = mode
                            update.toggle(skill)
                            state.setAgent(update)
                        } label: {
                            VStack(alignment:.leading,spacing:8) {
                                HStack {
                                    SkillIcon(skill:skill)
                                    Spacer(minLength:4)
                                    if active {
                                        Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(skill.title).font(.subheadline.weight(.semibold))
                                Text(skill.summary).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                            .frame(maxWidth:.infinity,minHeight:110,alignment:.topLeading)
                            .padding(14).contentShape(Rectangle())
                        }.buttonStyle(.plain).frost(21,interactive:true)
                            .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(active ? Color.accentColor : .clear,lineWidth:1.6).allowsHitTesting(false))
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .accessibilityHint(active ? "取消固定此技能" : "固定此技能")
                            .disabled(!active && mode.selection.count >= 3)
                    }
                }
            }.padding(.horizontal,20).padding(.bottom,20).padding(.top,8)
        }.scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
    }
}

// Skill and reasoning choices here belong to this chat only. Model settings
// continue to control normal chats even after switching out of Agent mode.
struct AgentControls: View {
    @EnvironmentObject private var state: ChatState
    let mode: AgentMode

    private var selection: String {
        guard let first = mode.pinned.first else { return "自动选技能" }
        return mode.pinned.count == 1 ? first.title : "\(first.title) +\(mode.pinned.count - 1)"
    }

    var body: some View {
        HStack(spacing:8) {
            Button { state.show(.skills) } label: {
                HStack(spacing:5) {
                    Image(systemName:"square.stack.3d.up.fill")
                    Text(selection).lineLimit(1).truncationMode(.middle)
                    Image(systemName:"chevron.down").font(.caption2.bold())
                }.frame(minHeight:44).contentShape(Rectangle())
            }.accessibilityLabel("选择技能，" + selection)
            Spacer(minLength:0)
            if let model = state.model {
                let chosen = mode.preference(for:model)
                Menu {
                    Section("思考深度 · AI 决定会额外请求一次模型") {
                        ForEach(model.efforts) { value in
                            Button {
                                var next = mode
                                next.effort = value
                                state.setAgent(next)
                            } label: {
                                Label(value.title,systemImage:value == chosen ? "checkmark" : "brain.head.profile")
                            }
                        }
                    }
                } label: {
                    HStack(spacing:4) {
                        Image(systemName:"brain.head.profile")
                        Text(chosen == .automatic ? "自动思考" : "思考 · " + chosen.title)
                        Image(systemName:"chevron.down").font(.caption2.bold())
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityLabel("思考深度，" + chosen.title)
            }
        }
        .font(.subheadline.weight(.medium)).foregroundStyle(.indigo)
        .padding(.horizontal,16).padding(.top,2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(state.running)
        .overlay(alignment:.bottom) { Divider().padding(.horizontal,16) }
    }
}

struct AgentLibrary: View {
    @EnvironmentObject private var state: ChatState
    @State private var draft: AgentMode
    @State private var search = ""

    init(mode: AgentMode?) {
        _draft = State(initialValue:mode ?? AgentMode())
    }

    private var results: [AgentSkill] { AgentSkill.catalog.filter { $0.matches(search) } }

    var body: some View {
        List {
            if search.trimmed.isEmpty {
                Section {
                    Button { draft.selection = [] } label: {
                        HStack(spacing:12) {
                            Image(systemName:"sparkles").foregroundStyle(.indigo).frame(width:36)
                            Text("AI 自动选技能").foregroundStyle(.primary)
                            Spacer()
                            if draft.selection.isEmpty { Image(systemName:"checkmark.circle.fill") }
                        }.frame(minHeight:40).contentShape(Rectangle())
                    }
                    if let model = state.model {
                        Picker("思考深度",selection:Binding(get:{ draft.preference(for:model) },set:{ draft.effort = $0 })) {
                            ForEach(model.efforts) { Text($0.title).tag($0) }
                        }
                    }
                } footer: {
                    Text("可固定最多 3 项，或让模型按任务组合。自动选技能和自动思考共用一次额外请求，可能计费。实际耗时由模型和服务商决定。")
                }
            }
            Section("内置技能 · 已选 \(draft.selection.count)/3") {
                if results.isEmpty {
                    ContentUnavailableView.search(text:search)
                }
                ForEach(results) { skill in
                    let selected = draft.selection.contains(skill.id)
                    Button {
                        draft.toggle(skill)
                    } label: {
                        HStack(spacing:12) {
                            SkillIcon(skill:skill)
                            VStack(alignment:.leading,spacing:4) {
                                Text(skill.title).font(.body.weight(.medium))
                                Text(skill.summary).font(.footnote).foregroundStyle(.secondary)
                                Text(verbatim:skill.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer(minLength:3)
                            if let index = draft.selection.firstIndex(of:skill.id) {
                                Image(systemName:"\(index + 1).circle.fill").foregroundStyle(Color.accentColor)
                            } else { Image(systemName:"circle").foregroundStyle(.tertiary) }
                        }
                        .padding(.vertical,5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .disabled(!selected && draft.selection.count >= 3)
                }
            }
            Section {
                Text("技能结合当前模型、已有附件、联网和预览功能工作。生成 Office 或 PDF 文件需模型支持并开启文件工具。")
                Text("自动选择仅向当前模型发送本轮和上一轮提问节选、附件类型及技能信息。未匹配成功时会尝试本地匹配。")
                Link("热门技能参考 · skills.sh",destination:URL(string:"https://skills.sh/")!)
            }.font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Agent 技能库").navigationBarTitleDisplayMode(.inline)
        .searchable(text:$search,prompt:"搜索技能、用途或文件格式")
        .safeAreaInset(edge:.bottom) {
            Button {
                if let model = state.model { draft.effort = draft.preference(for:model) }
                state.setAgent(draft)
            } label: {
                Text(state.running ? "请等待本轮完成" : (state.inAgent ? "应用到当前对话" : "开启 Agent 工作模式"))
                    .font(.headline).frame(maxWidth:.infinity,minHeight:42)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(state.running)
            .padding(.horizontal,20).padding(.vertical,10).background(.ultraThinMaterial)
        }
    }
}

struct AgentReceipt: View {
    let run: AgentRun
    @State private var open = false
    private var title: String {
        let tasks = run.skills.map(\.title)
        if tasks.isEmpty { return run.agent ? "Agent" : "自动思考" }
        return tasks.joined(separator:" · ")
    }
    private var depth: String {
        if run.depth == .standard { return "模型默认" }
        return (run.automaticDepth ? "AI 选择" : "已指定") + " · " + run.depth.title
    }

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Button { open.toggle() } label: {
                HStack(spacing:7) {
                    Image(systemName:run.agent ? "square.stack.3d.up.fill" : "brain.head.profile")
                        .foregroundStyle(.indigo)
                    Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                    Spacer(minLength:4)
                    Text(depth).font(.caption).foregroundStyle(.secondary)
                    Image(systemName:open ? "chevron.up" : "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                }.frame(minHeight:34).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(open ? "已展开" : "已收起")
            if open {
                if run.localFallback {
                    Label("未获得完整的模型选择，已使用本地匹配或默认强度。",systemImage:"info.circle")
                }
                if !run.skills.isEmpty {
                    Text(run.manualSkills ? "手动选择的技能" : "本轮匹配的技能").fontWeight(.semibold)
                    ForEach(run.skills) { skill in
                        Label(skill.title + " · " + skill.summary,systemImage:skill.symbol)
                    }
                }
                if run.usedParameter {
                    Text("本轮请求的推理强度为「" + run.depth.title + "」。实际耗时由模型决定。")
                } else if run.automaticDepth {
                    Text("通过提示让模型自行安排思考，未发送固定推理参数。")
                } else { Text("使用服务商默认推理设置。") }
            }
        }
        .font(.footnote).foregroundStyle(open ? Color.secondary : Color.primary)
        .padding(.horizontal,12).padding(.vertical,6)
        .background(Color.indigo.opacity(0.055),in:RoundedRectangle(cornerRadius:16))
    }
}

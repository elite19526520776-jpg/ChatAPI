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

// A single compact entry point keeps the same composer in both modes.
// Full skill selection and the per-chat reasoning preference live in the sheet.
struct SkillChoice: View {
    @EnvironmentObject private var state: ChatState
    let mode: AgentMode

    private var title: String {
        let skills = mode.pinned
        guard let first = skills.first else { return "Auto Skills" }
        return skills.count == 1 ? first.title : "\(first.title) +\(skills.count - 1)"
    }

    var body: some View {
        Button { state.show(.skills) } label: {
            HStack(spacing:4) {
                Image(systemName:mode.pinned.first?.symbol ?? "sparkles")
                    .font(.system(size:13,weight:.semibold))
                Text(title).font(.system(size:14,weight:.medium)).lineLimit(1).minimumScaleFactor(0.86)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
            }
            .foregroundStyle(Color.indigo)
            .padding(.horizontal,9)
            .frame(height:32)
            .background(Color.indigo.opacity(0.095),in:Capsule())
            .frame(height:44).contentShape(Rectangle())
        }
        .buttonStyle(ComposerPress())
        .accessibilityLabel("选择技能")
        .accessibilityValue(mode.pinned.isEmpty ? "自动选择" : mode.pinned.map(\.title).joined(separator:"、"))
        .accessibilityHint("打开技能库，选择自动或手动技能和思考深度")
        .disabled(state.running)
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

    private func apply(example: String? = nil) {
        guard !state.running else { return }
        if let example {
            guard state.draft.isEmpty,!state.writingMemory else { return }
            state.draft = example
        }
        state.setAgent(draft)
    }

    var body: some View {
        List {
            if search.trimmed.isEmpty {
                Section {
                    Button { draft.selection = [] } label: {
                        HStack(spacing:12) {
                            Image(systemName:"sparkles").foregroundStyle(.indigo).frame(width:36)
                            Text("Auto Skills · 自动选择").foregroundStyle(.primary)
                            Spacer()
                            if draft.selection.isEmpty { Image(systemName:"checkmark.circle.fill") }
                        }.frame(minHeight:40).contentShape(Rectangle())
                    }
                    if let model = state.model {
                        Picker("思考深度",selection:$draft.effort) {
                            ForEach(Effort.allCases) { Text($0.title).tag($0) }
                        }
                        if !model.efforts.contains(draft.effort) {
                            Text("当前接口通过提示词引导此档位。").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("可固定最多 3 项，或让模型按任务组合。自动选技能和自动思考共用一次额外请求，可能计费。实际耗时由模型和服务商决定。")
                }
            }
            Section("Skills · 已选 \(draft.selection.count)/3") {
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
                    if selected && draft.selection.count == 1 && state.draft.isEmpty && !state.writingMemory {
                        Button { apply(example:skill.example) } label: {
                            VStack(alignment:.leading,spacing:6) {
                                Label("使用示例填入草稿",systemImage:"arrow.down.left")
                                    .font(.subheadline.weight(.medium))
                                Text(skill.example.trimmed).font(.footnote)
                                    .foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .padding(.leading,48).padding(.vertical,5).contentShape(Rectangle())
                        }.buttonStyle(.borderless).disabled(state.running)
                    }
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
            Button { apply() } label: {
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
                } else if run.depth.isFixed {
                    Text("本轮通过提示词引导「" + run.depth.title + "」强度，未发送固定推理参数。")
                } else { Text("使用服务商默认推理设置。") }
            }
        }
        .font(.footnote).foregroundStyle(open ? Color.secondary : Color.primary)
        .padding(.horizontal,12).padding(.vertical,6)
        .background(Color.indigo.opacity(0.055),in:RoundedRectangle(cornerRadius:16))
    }
}

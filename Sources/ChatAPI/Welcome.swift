import SwiftUI

struct Welcome: View {
    @EnvironmentObject private var state: ChatState
    @Environment(\.accessibilityReduceMotion) private var reduce
    let expanded: Bool
    @Binding var suggestions: Bool
    let fill: (String) -> Void
    @State private var index = 0
    @Namespace private var deck

    private struct Idea {
        let icon: String
        let title: String
        let detail: String
        let action: String
        let prompt: String
    }

    private let cards = [
        Idea(icon:"🌍",title:"今日要闻",detail:"快速了解今天发生的大事",
             action:"查看今日要闻",prompt:"请简明梳理今天发生的重要新闻，说明发生了什么、有什么影响，并附上可核实的来源和日期。如果无法获取实时信息，请直接说明。"),
        Idea(icon:"📊",title:"把一组数据画成图",
             detail:"输入几组数字，回答里的数据表可以切换成条形图。点按图中的条形就能查看具体数值。",
             action:"开始分析",prompt:"请把以下数据整理成 Markdown 表格。第一列写项目名称，其余列只填数字，单位写在表头。再说明最值得注意的差异。\n"),
        Idea(icon:"🎒",title:"安排这周的学习和运动",
             detail:"留出上课、通勤和休息的时间，看看哪几天适合集中复习，哪几天适合运动。",
             action:"制定一周计划",prompt:"帮我用一张周计划表安排学习、运动和休息。先问我有哪些固定安排和希望完成的目标。"),
        Idea(icon:"🧭",title:"选出更合适的方案",
             detail:"列出你正在考虑的几个选择，按预算、时间和实际需要逐项比较。",
             action:"对比方案",prompt:"请先确认我的需求和预算，再用表格比较以下方案的优缺点。请标出还不能确定的地方。\n"),
        Idea(icon:"💡",title:"讲懂一道难题",
             detail:"拍下题目或粘贴文字，先拿到一个提示，再对照例子理解关键步骤。",
             action:"开始讲题",prompt:"请先给我一个提示，等我尝试后再分步骤讲解这道题。最后帮我总结易错点。\n")
    ]

    private var greeting: some View {
        let hour = Calendar.current.component(.hour,from:Date())
        let day = hour < 6 ? "夜深了" : hour < 12 ? "早上好" : hour < 18 ? "下午好" : "晚上好"
        let preferences = state.library.preferences
        let name = state.canUsePreferences && preferences.enabled ? preferences.name.trimmed : ""
        let hello = name.isEmpty ? day : day + "，" + name
        return VStack(spacing:6) {
            Text(state.temporary ? "临时聊天" : hello).lineLimit(2)
            Text(state.temporary ? "不会出现在本机历史中" : "今天想探索什么？")
                .foregroundStyle(.secondary)
        }
        .font(.system(size:19)).multilineTextAlignment(.center)
        .matchedGeometryEffect(id:"greeting",in:deck)
    }

    var body: some View {
        if suggestions && !expanded && !state.temporary {
            ScrollView {
                VStack(spacing:18) {
                    greeting.padding(.vertical,24)
                    ForEach(cards.indices,id:\.self) { n in
                        let key = (n + index) % cards.count
                        idea(cards[key])
                            .matchedGeometryEffect(id:key,in:deck)
                            .transition(reduce ? .opacity : .opacity.combined(with:.offset(y:CGFloat(n) * 26)))
                    }
                }.padding(.horizontal,21).padding(.bottom,46)
            }.scrollIndicators(.hidden)
            // The final card can scroll completely above the feathered edge.
            .mask {
                VStack(spacing:0) {
                    Rectangle()
                    LinearGradient(colors:[.black,.black.opacity(0.72),.clear],
                                   startPoint:.top,endPoint:.bottom)
                        .frame(height:38)
                }
            }
        } else {
            VStack(spacing:0) {
                Spacer(minLength:0)
                greeting
                if !expanded && !state.temporary {
                    Button { suggestions = true } label: {
                        compact(cards[index]).id(index)
                            .transition(reduce ? .opacity : .softSwap)
                    }
                    .buttonStyle(.plain)
                    .matchedGeometryEffect(id:index,in:deck)
                    .background {
                        ZStack {
                            deckEdge(inset:18,rise:14,alpha:0.055)
                            deckEdge(inset:9,rise:7,alpha:0.11)
                        }.mask(LinearGradient(colors:[.clear,.clear,.black],startPoint:.top,endPoint:.bottom))
                    }
                    .padding(.horizontal,21).padding(.top,26)
                    .accessibilityHint("轻点展开所有建议，左右滑动切换")
                    .simultaneousGesture(DragGesture(minimumDistance:18,coordinateSpace:.global).onEnded { drag in
                        guard drag.startLocation.x > HistoryReveal.edgeWidth,
                              abs(drag.translation.width) > max(28,abs(drag.translation.height)) else { return }
                        withAnimation(reduce ? nil : .snappy(duration:0.26)) {
                            index = (index + (drag.translation.width < 0 ? 1 : cards.count - 1)) % cards.count
                        }
                    })
                }
                Spacer(minLength:0)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }

    private func deckEdge(inset: CGFloat,rise: CGFloat,alpha: Double) -> some View {
        RoundedRectangle(cornerRadius:25,style:.continuous)
            .strokeBorder(Color.primary.opacity(alpha),lineWidth:0.8)
            .padding(.horizontal,inset).offset(y:rise)
    }

    private func compact(_ card: Idea) -> some View {
        HStack(spacing:14) {
            Text(card.icon).font(.system(size:33))
            VStack(alignment:.leading,spacing:4) {
                Text(card.title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                Text(card.detail).font(.system(size:14)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if index == 0 {
                Image(systemName:"arrow.up.right").font(.subheadline.weight(.medium)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal,15).frame(height:67).contentShape(Rectangle())
        .frost(26,interactive:true)
    }

    private func idea(_ card: Idea) -> some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Text(card.icon).font(.system(size:32))
                Text(card.title).font(.headline)
            }
            Text(card.detail).foregroundStyle(.secondary).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
            Button {
                suggestions = false
                fill(card.prompt)
            } label: {
                Text(card.action).font(.subheadline.weight(.semibold))
                    .frame(maxWidth:.infinity,minHeight:44)
                    .overlay(Capsule().strokeBorder(.secondary.opacity(0.32),lineWidth:0.75))
                    .contentShape(Capsule())
            }.buttonStyle(.plain)
        }
        .padding(19).frost(25)
    }
}

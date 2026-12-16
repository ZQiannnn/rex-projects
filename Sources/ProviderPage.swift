import SwiftUI

struct ProviderPage: View {
    @ObservedObject var editor: ProviderEditor
    let back: () -> Void
    @FocusState private var nameFocused:Bool
    @State private var retry = 0

    var body:some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            Group {
                if editor.ready { form }
                else if editor.error.isEmpty { ProgressView().controlSize(.small) }
                else {
                    VStack(spacing:12) {
                        Text(editor.error).foregroundStyle(.secondary)
                        Button(L("重新读取")) { retry += 1 }
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.chrome)
        }.frame(width:726,height:460).tint(Ink.mint)
            .task(id:retry) { await editor.load() }
    }

    private var sidebar:some View {
        VStack(alignment:.leading,spacing:14) {
            Button(action:back) {
                Label(L("AI 与出口"),systemImage:"chevron.backward")
                    .foregroundStyle(Ink.mint).padding(.leading,7)
            }.buttonStyle(.plain).keyboardShortcut("[",modifiers:.command)
            HStack {
                Text(L("供应商")).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button {
                    editor.select(ProviderDraft())
                    nameFocused = editor.draft.id == nil
                } label: {
                    Image(systemName:"plus").frame(width:22,height:22).contentShape(Rectangle())
                }.disabled(!editor.ready).buttonStyle(.plain).help(L("新增供应商")).accessibilityLabel(L("新增供应商"))
            }.padding(.horizontal,7)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing:4) {
                        ForEach(editor.rows,id:\.id) { row in
                            providerRow(row).id(row.id ?? "")
                        }
                        if editor.ready && editor.draft.id == nil {
                            providerRow(ProviderDraft()).id("")
                        }
                    }
                }.onChange(of:editor.draft.id) { _,id in
                    scroll.scrollTo(id ?? "")
                }
            }
        }.padding(.horizontal,10).padding(.top,19).padding(.bottom,10)
            .frame(width:183).background(Ink.rail)
    }

    private func providerRow(_ row:ProviderDraft) -> some View {
        let active = editor.draft.id == row.id
        let selected = editor.selectedBy(row)
        let services = [row.claudeURL.isEmpty ? nil : "Claude",row.codexURL.isEmpty ? nil : "Codex"].compactMap { $0 }.joined(separator:" · ")
        return Button {
            editor.select(row)
        } label: {
            HStack(spacing:9) {
                Group {
                    if row.id == nil { Image(systemName:"plus") }
                    else { Text(String(row.name.prefix(1)).uppercased()) }
                }.font(.system(size:13,weight:.medium,design:.rounded))
                    .frame(width:27,height:27).foregroundStyle(active ? Ink.mint : .secondary)
                    .background((active ? Ink.mint : Color.white).opacity(0.09),in:RoundedRectangle(cornerRadius:7))
                VStack(alignment:.leading,spacing:3) {
                    Text(row.id == nil ? L("新供应商") : row.name).font(.system(size:12.5,weight:.medium))
                    if row.id != nil {
                        Text(selected.isEmpty ? services : "✓ " + selected)
                            .font(.system(size:10.5)).foregroundStyle(selected.isEmpty ? Color.secondary : Ink.mint)
                    }
                }.lineLimit(1).truncationMode(.tail)
                Spacer(minLength:0)
            }.padding(.horizontal,9).frame(height:48)
                .background(active ? Ink.mint.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(selected.isEmpty ? (row.id == nil ? L("新供应商") : row.name) : row.name + " · " + selected + L(" 已选用"))
    }

    private var form:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Text(editor.draft.id == nil ? L("新增供应商") : L("编辑供应商"))
                    .font(.system(size:16,weight:.semibold))
                Spacer()
                if editor.draft.hasKey {
                    Label(L("密钥已保存"),systemImage:"lock.fill").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(height:24).padding(.bottom,13)
            panel {
                input(L("名称")) { TextField(L("供应商名称"),text:$editor.draft.name).focused($nameFocused) }
                Divider()
                input("API Key") {
                    SecureField(editor.draft.hasKey ? L("留空保留原密钥，输入新值替换") : L("输入密钥，仅保存在本机"),text:$editor.draft.key)
                }
            }
            service(claude:true,url:$editor.draft.claudeURL,model:$editor.draft.claudeModel)
            service(claude:false,url:$editor.draft.codexURL,model:$editor.draft.codexModel)
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Toggle(L("直连此供应商，绕过代理"),isOn:$editor.draft.bypass).controlSize(.small)
                    if editor.draft.bypass {
                        Text(L("直连使用系统网络访问所填 HTTPS 地址，支持公网和私网。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if editor.draft.id != nil {
                    let inUse = !editor.selectedBy(editor.draft).isEmpty
                    Button(action:editor.remove) {
                        Image(systemName:"trash").foregroundStyle(.secondary).frame(width:22,height:22).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(inUse).accessibilityLabel(L("删除供应商"))
                        .help(inUse ? L("请先为已选用此供应商的客户端切换供应商") : L("删除供应商及本机密钥"))
                }
            }.frame(height:44)
            Spacer(minLength:0)
            Divider()
            HStack(spacing:12) {
                if !editor.error.isEmpty {
                    Text(editor.error).foregroundStyle(.orange).lineLimit(2).help(editor.error)
                } else if editor.dirty {
                    Text(L("有未保存的更改")).foregroundStyle(.secondary)
                } else if editor.saved {
                    Label(L("已保存"),systemImage:"checkmark").foregroundStyle(Ink.mint)
                } else {
                    Text(L("只需填写使用的接口。模型留空时沿用客户端设置。")).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                Button(L("保存")) { editor.save() }
                    .keyboardShortcut("s",modifiers:.command).buttonStyle(.borderedProminent)
                    .disabled(!editor.dirty)
            }.font(.callout).frame(height:44)
        }.padding(.horizontal,22).padding(.top,18).padding(.bottom,4)
            .onSubmit { if editor.dirty { editor.save() } }
    }

    private func service(claude:Bool,url:Binding<String>,model:Binding<String>) -> some View {
        VStack(spacing:5) {
            HStack(spacing:6) {
                AgentIcon(mark:claude ? .claude : .codex)
                Text(claude ? "Claude" : "Codex").fontWeight(.medium)
                Text(claude ? "Messages" : "Responses").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if claude {
                    Picker(L("Claude 认证方式"),selection:$editor.draft.auth) {
                        Text("API Key").tag("api_key")
                        Text("Bearer Token").tag("bearer")
                    }.labelsHidden().controlSize(.small).fixedSize()
                        .help(L("API Key 使用 x-api-key，Bearer Token 使用 Authorization"))
                }
            }.frame(height:22)
            panel {
                input(L("地址")) {
                    TextField(claude ? "https://gateway.example.com" : "https://gateway.example.com/v1",text:url)
                        .accessibilityLabel(claude ? L("Claude 网关地址") : L("Codex 网关地址"))
                }
                Divider()
                input(L("模型")) {
                    TextField(L("客户端默认"),text:model)
                        .accessibilityLabel(claude ? L("Claude 模型") : L("Codex 模型"))
                }
            }
        }.padding(.top,15)
    }

    private func panel<Content:View>(@ViewBuilder content:() -> Content) -> some View {
        VStack(spacing:0) { content() }
            .padding(.horizontal,12).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
    }
    private func input<Content:View>(_ label:String,@ViewBuilder content:() -> Content) -> some View {
        HStack(spacing:9) {
            Text(label).foregroundStyle(.secondary).frame(width:58,alignment:.leading)
            content().textFieldStyle(.plain).lineLimit(1)
        }.font(.system(size:12.5)).frame(height:36)
    }
}

# 鹿语 · Lumo

适用于 iPhone 的独立 SwiftUI 客户端，支持 iOS 17 或更新版本。界面按五张参考图实现。应用只连接你配置的模型服务，无需登录 ChatGPT。项目不含账号、API Key、签名证书或预置聊天记录。

## 在 Windows 上用 XWinCode 打开

1. 将源码 ZIP 完整解压到可写目录，例如 `D:\Apps\Lumo`。用 XWinCode 的「打开文件夹」选中同时包含 `Package.swift` 和 `xtool.yml` 的那一级。不要单独打开 Sources。
2. 选择 iOS 设备目标。普通编译用「构建」，导出未签名 IPA 用「归档」。在工程目录下的 WSL 终端可执行相同命令。
3. 需要上机时，在 XWinCode 配置自己的 Apple 签名账号，连接并信任 iPhone，按提示启用开发者模式，选择对应手机后点「运行」。若 Bundle ID 被占用，请先将 `xtool.yml` 的 `bundleID` 改为自己的唯一值，例如 `com.yourname.lumochat`。更新时保留原标识符和签名团队，避免无法访问原应用数据。
4. 归档文件位于 `xtool/Lumo.ipa`。未签名文件不能直接点开安装。这个工程使用系统框架，无须下载 SwiftPM 第三方依赖。无需另外创建 Xcode 工程。

```bash
# 在工程根目录的 WSL 终端执行
xtool dev build -c debug
xtool dev build -c release --ipa
```

## 第一次对话

点首页右下角的四圈图标，进入「模型管理」，选服务商预设或「添加模型」。也可点输入框左边的加号进入。填入服务商给你的 HTTPS 地址、API Key 和模型 ID。显示名称可自定，界面显示名与实际请求用的 ID 分开保存。

| 接口协议 | 地址示例 | 应用调用的路径 |
| --- | --- | --- |
| Chat Completions | https://api.deepseek.com/v1 | /chat/completions |
| Chat Completions | https://api.siliconflow.cn/v1 | /chat/completions |
| Chat Completions | https://dashscope.aliyuncs.com/compatible-mode/v1 | /chat/completions |
| Chat Completions | https://openrouter.ai/api/v1 | /chat/completions |
| Responses | https://api.openai.com/v1 | /responses |
| Anthropic Messages | https://api.anthropic.com/v1 | /messages |

- 基础地址需包含服务商要求的版本路径。也支持直接填完整聊天地址。地址不能带查询参数、账号或密码。前两种协议用 Bearer 鉴权，Anthropic 使用 x-api-key。实际服务商、模型 ID、费用和权限以你的账号为准。
- 「拉取列表」请求同级的 `/models`。若服务不支持列表，直接填写模型 ID。「测试连接」会向目标接口发送一次「只回复 OK」，可能计费。保存后回聊天页点发送。
- 再添加模型可重复以上流程，编辑现有配置时也可用「另存为新模型」。更改地址会清空编辑框中的密钥。左滑配置可删除。点开输入框后，点模型名切换模型或推理强度。只有支持推理参数的模型才建议调高强度。遇到 HTTP 400，先改回默认推理强度，关掉自定义温度，再确认协议和图片支持。
- 流式回复支持 SSE。若服务商只支持一次性 JSON，在模型编辑页关闭「流式输出」。网络报错或中断时，可以重新生成。密钥无效时检查 HTTP 401/403，路径不匹配时检查 HTTP 404，频率或额度超限时检查 HTTP 429。

## 操作位置

| 入口 | 可用操作 |
| --- | --- |
| 左上角双横线、屏幕左边缘右滑 | 历史聊天、置顶、项目、全局搜索、设置、新建。向左滑关闭侧栏 |
| 首页叠卡 | 左右滑切换建议，点按把模板放入草稿 |
| 底部首页、小鹿、更多 | 新建普通对话，修改角色提示词并开始小鹿聊天，管理模型和归档 |
| 输入框加号 | 选照片、导入文本、管理模型。新聊天时可开启临时模式 |
| 右上角波形与输入框话筒 | 波形进入语音对话，话筒用于听写。确认发送后才提交文本，语音页可朗读回答 |
| 回答下方 | 复制、本机评价、朗读、系统分享、重新生成，代码块可单独复制 |
| 聊天右上角省略号 | 新建、分享、置顶、添加到项目、锁定、查看附件、查找、归档和删除。点菜单中的灰色标题重命名 |

问候按设备日期变化。系统键盘、状态栏、灵动岛由 iOS 提供。推荐卡是可编辑的提示词，不会自动联网追踪。语音使用系统听写和朗读，部分设备可能使用 Apple 的识别服务。应用不包含官方账户同步或官方实时语音服务。

## 数据和限制

- API Key 存储在设备钥匙串。普通聊天、模型信息和附件以 AES-GCM 加密存放在应用目录，不参与云备份。锁定聊天通过系统身份验证打开。更换手机或卸载前请先分享保存重要对话。分享聊天会输出明文，包括文本附件内容，不含图片二进制。
- 每次发送会把当前会话的上下文及附件交给所选接口。切换到不同请求地址后需要确认。临时聊天不写入本机历史，模型服务商仍可能保留请求。
- 单条消息最多 4 个附件。照片最长边缩小到 1536 像素，需模型支持图片。文本附件限非空 UTF-8 文件，每个不超过 256 KB。请求体上限 24 MB，响应解析上限 12 MB，本机 JSON 记录上限 100 MB。超出限制请减少附件、清理历史或开始新对话。

## 离线检查

在 WSL 中，进入工程根目录运行下列命令。检查会构造虚拟请求并解析固定样例，不会连接模型服务。

```bash
swiftc Sources/Lumo/Models.swift Sources/Lumo/Wire.swift Checks/Run.swift -o /tmp/LumoChecks
/tmp/LumoChecks
```

检查范围包括 URL 处理、三种协议、请求鉴权字段、附件、多轮上下文、中文流式分片、普通 JSON、错误状态、搜索和历史编解码。设备签名、语音权限、Face ID、键盘和真实模型返回需要在 iPhone 上验证。

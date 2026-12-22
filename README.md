# Pocket · 用手机接着做 Mac 上的 Codex 任务

离开工位后，想知道测试跑完没有？打开手机浏览器，找到 Mac 上那条 Codex 对话，看看最新进展，再发一句「只重跑失败的用例，先别改代码」。回来时，记录还在原来的对话里。

**[下载 Mac 版](https://github.com/peiliangauto/codex-pocket/releases/latest) · [首次连接](#首次连接) · [多台电脑](#多台电脑) · [常见问题](#常见问题) · [详细指南](docs/guide.md)**

<p align="center">
  <img src="docs/images/conversations.png" width="31%" alt="按标题或项目搜索已有对话">
  <img src="docs/images/conversation.png" width="31%" alt="阅读 Codex 回复并继续提问">
  <img src="docs/images/switch.png" width="31%" alt="从当前对话切换到另一台 Mac">
</p>

*图中是实际手机网页，使用虚构的项目和消息演示。*

- **继续工作**　按标题或项目找对话，查看进度、历史和图片。也可以选一个已有项目，新建对话。
- **发文字和截图**　拍照、选图或粘贴截图，每条最多 4 张。手机会先压缩成静态 JPEG。
- **切换 Mac**　每台 Mac 保留自己的 ChatGPT 账号和项目。配对一次后，用同一个手机浏览器打开书签即可。

Pocket 是非官方的 macOS 工具。它从 Mac 本地读取 Codex 历史，通过系统辅助功能操作 ChatGPT 输入框，任务仍在原来的 Mac 上运行。手机只需浏览器和 Tailscale，无需填写 OpenAI API Key。普通 ChatGPT 云端聊天不在支持范围内。

> [!IMPORTANT]
> **每人安装在自己的 Mac 上，只配对自己的手机。** 配对后可以读取该 macOS 用户的本地 Codex 历史。开启辅助功能后，还可以以这台 Mac 上 Codex 的现有权限发起任务。给同事分享仓库或安装包，请勿转发自己的二维码、配对码或浏览器登录凭据。

## 首次连接

### 1. 准备 Mac 和手机

- **Mac** 需要 macOS 13 或更高版本，支持 Apple 芯片和 Intel。打开 ChatGPT 中的 Codex，在一个本地项目里完成至少一轮对话。ChatGPT 自身的系统要求也要满足。
- **两端** 都安装 [Tailscale](https://tailscale.com/download) 并使用自己的同一账号登录。公司设备请按部门的网络与软件安装要求操作。Mac 按提示允许网络扩展和 VPN，手机允许使用 Tailscale DNS。
- **网络** 在 [Tailscale DNS 设置](https://login.tailscale.com/admin/dns) 确认已启用 MagicDNS 和 HTTPS Certificates。受管理的网络可请管理员确认 [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) 可用。无需配置路由器端口转发。

### 2. 安装 Pocket

打开仓库首页右侧的 [Releases](https://github.com/peiliangauto/codex-pocket/releases/latest)，在最新版的 **Assets** 里下载 **`Pocket.zip`**。解压后，把 `Pocket.app` 拖进「应用程序」再打开。GitHub 自动生成的 Source code 压缩包仅含源码。

如需校验文件，下载同一版本的 `SHA256SUMS.txt`，在两个文件所在目录运行 `shasum -a 256 -c SHA256SUMS.txt`，确认显示 `Pocket.zip: OK`。

试用版使用本地临时签名，未经 Apple 公证。若 macOS 阻止打开，可按下方说明从源码构建，或联系设备管理员。请保留系统安全设置。

### 3. 扫码，先验证能读

1. 在 Mac 的 Pocket 窗口等二维码出现。若先打开了 Pocket 再登录 Tailscale，点「连接手机网络」。
2. 打开手机自带的相机，对准二维码，轻点弹出的链接。也可以在常用浏览器输入窗口下方的固定网址，再填 12 位配对码。配对码 5 分钟有效，只用一次。
3. 确认手机显示了刚才的对话，**收藏地址栏里的固定网址**。下次从书签打开。若窗口显示「固定入口」而你还没配对，点「生成配对码」。

### 4. 按需开通发送

只想看进度可以停在上一步。需要发消息时，在 Pocket 点「允许辅助功能」，到「系统设置 → 隐私与安全性 → 辅助功能」打开 Pocket。列表里找不到时，点「＋」选择刚安装的 `Pocket.app`。

让 Mac 保持唤醒、解锁，保存并清空 ChatGPT 输入框里的草稿。先在一条空闲的测试对话里发一句「只回复收到，不调用工具，也不修改文件」。发送期间请暂时别操作 Mac 的窗口、键盘和剪贴板。

| 手机上看到的状态 | 接下来怎么做 |
| --- | --- |
| Mac 已请求发送 | 已请求点击发送或按回车，等本地历史确认，避免再点一次。 |
| 已发送 | 该消息已出现在 Mac 的对话记录里，Codex 可能还在生成回复。 |
| 长时间没确认 | 先检查原对话和 Mac 输入框。断网后 Pocket 会查回执，不会自动重发。 |

## 多台电脑

在每台 Mac 重复上述步骤，分别配对。手机点右上角「切换」，确认目标机名再发送。绿点表示 Tailscale 在线，Pocket 也需要在运行。

默认可以单独打开另一台 Mac。想在原页面切换并保留各自的草稿，请按[双向配置示例](docs/guide.md#在一页里切换-mac)登记你自己信任的设备。刷新页面会清空未提交的草稿。建议为每台 Mac 各存一个书签，方便初始入口离线时直接访问。

## 常见问题

| 遇到的情况 | 先检查这里 |
| --- | --- |
| 在外面能用吗？ | 可以。两端连接到同一个 Tailscale 网络，Mac 保持唤醒并运行 Pocket。锁屏时无法发送。不要为了远程使用而在无人看管的地方让电脑保持解锁。 |
| 没有二维码，或手机打不开 | 先点「本机预览」检查网页，再确认 Tailscale 登录、DNS 和 HTTPS 设置。预览会替换旧配对码，请重新生成。首次签发证书可能需要稍等。 |
| 总让我配对 | 用上次配对的浏览器和同一个用户配置打开书签。无痕窗口、应用内浏览器和清除网站数据都可能丢失配对。 |
| 能看不能发 | 检查是否已归档、任务仍在运行、Mac 已锁定或缺少辅助功能权限。更新 Pocket 后可能需重新授权。 |
| 文字停在 Mac 输入框 | 先看 Pocket 窗口底部的状态。确认原对话没有同一条消息后再决定是否提交。 |
| 新建时项目不匹配 | 在 Mac 的 Codex 里选中该本地项目，完成一轮对话后刷新。核对完整路径，尤其是同名目录。 |
| 手机丢了或停止试用 | 在各台 Mac 点「撤销所有配对」。按 ⌘Q 退出 Pocket 会停止网页服务，单独关窗口会继续运行。 |

## 数据和权限

手机浏览器通过 Tailscale 私网 HTTPS 连接目标 Mac。Pocket 在本机监听 `127.0.0.1:18731`，默认通过 `8443` 提供服务。配对凭据按浏览器和 Mac 分开管理。切换 ChatGPT 账号不会隔离同一 macOS 用户的历史记录。

发送会临时使用剪贴板，剪贴板管理器可能保留内容。部分短文本会通过本机链接预填，系统或应用可能记录链接。请勿发送密码、密钥或未经允许的工作资料。详见[发送机制、配对保存和撤销](docs/guide.md)。

## 从源码构建

安装 Xcode Command Line Tools，在仓库根目录运行以下命令。

```sh
bash build.sh
open dist/Pocket.app
```

构建会生成通用版 `dist/Pocket.app` 和 `dist/Pocket.zip`。长期使用请将应用移至固定位置后再授权。需要运行测试时，请参阅[构建与测试](docs/guide.md#构建与测试)。

## 试用反馈

遇到问题时，请记录 macOS、ChatGPT 和 Pocket 版本、手机浏览器、操作步骤、预期结果和实际提示。反馈前请遮住二维码、配对码、设备域名、项目路径和对话内容。桌面版更新可能改变数据库或输入框行为，这些信息能帮助复现问题。

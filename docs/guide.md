# Pocket 使用指南

[回到首页和首次安装](../README.md) · [多台 Mac](#在一页里切换-mac) · [消息如何发送](#读写行为) · [图片](#发送与查看图片) · [排障与撤销](#连接与撤销)

## 在一页里切换 Mac

每台电脑都应运行 Pocket 1.6 或以上版本，登录同一 Tailscale 账号，且各自已能在手机上单独打开。每台电脑使用自己的 ChatGPT 账号。使用不同 Tailscale 账号的同事各自部署即可，无需互相添加电脑。

### 两台电脑的配置示例

假设两台 Mac 的 Pocket 窗口分别显示 `https://air.example.ts.net:8443/` 和 `https://mini.example.ts.net:8443/`。下面的域名是示例，请替换成窗口中显示的**实际域名和端口**，不带 `https://` 和末尾的斜杠。先在两台 Mac 按 ⌘Q 退出 Pocket。

在 Air 的「终端」里添加 mini 的入口。

```sh
defaults write local.pocket.codexrelay PanelHosts -array-add mini.example.ts.net:8443
```

在 mini 的「终端」里添加 Air 的入口。

```sh
defaults write local.pocket.codexrelay PanelHosts -array-add air.example.ts.net:8443
```

重新打开两台 Mac 的 Pocket。先保存手机草稿再刷新。点「切换」后，目标应显示「切换」。首次使用可在页面内输入目标 Mac 的配对码。点左上角「返回」可回到原来的对话。

- **三台及以上**　每台都添加其余各台的入口。运行 `defaults read local.pocket.codexrelay PanelHosts` 可检查当前名单。
- **端口冲突**　若 mini 的 8443 已有用途，在每台 Mac（包括 mini 自身）退出 Pocket 后运行 `defaults write local.pocket.codexrelay AlternateHTTPSHosts -array-add mini.example.ts.net`。替换域名，不带端口。在其他电脑的 PanelHosts 中将这台 mini 按 `mini.example.ts.net:8444` 添加。已有服务无需停用。
- **恢复单独打开**　在对应 Mac 退出 Pocket 后运行 `defaults delete local.pocket.codexrelay PanelHosts` 可清除本机所有页内切换配置。重启 Pocket 后刷新网页。此操作保留配对记录。

只有同账号、同网络、双向登记的设备才可互相嵌入专用页面。手机分别连接各台 Mac 的 HTTPS 服务，连接许可和配对分别生效。只登记自己信任并运行 Pocket 的电脑。浏览器若限制嵌入页面的登录状态，可直接访问目标 Mac 的书签。

## 下次直接打开

- 将每台 Mac 的固定网址存为手机浏览器书签。保持 Tailscale 已连接、Mac 已唤醒并运行 Pocket。无需再点“生成配对码”。固定入口不含配对码，未配对的浏览器无法直接读写。
- 已配对的浏览器打开旧的扫码链接也会先检查已有配对。若网页已加载但暂时联系不上 Mac，会自动重试。若浏览器连网页都打不开，恢复网络后再打开书签。
- 配对按浏览器和 Mac 分开保存。请使用同一个普通浏览器窗口或同一个浏览器个人资料。无痕模式、应用内临时浏览器、独立的主屏幕网页、清除网站数据、换浏览器或变更 Mac 域名，都可能需要重新配对。
- 若手机丢失，在各台 Mac 及时点击“撤销所有配对”。

## 读写行为

- 列表可按标题和项目路径搜索，归档只读。每次读取最近 60 条文字消息，向上加载更早的内容。展示本地 Codex 用户和助手文字、可用的图片附件和生成图，不含普通 ChatGPT 云端聊天、工具日志、内部推理或子任务。
- 新建时选择已有 Codex 项目的本地目录。对话在首次发送时创建。发送前请保存桌面草稿，不同的文字草稿会阻止发送。1.6.1 在已有对话中收到相同的纯文字提交时，如果能确认本机草稿一致且未检测到附件，将直接核对该草稿，跳过粘贴。重试前请先确认记录中没有同一条消息。Mac 需要唤醒、解锁，发送期间不要操作键盘、窗口和剪贴板。不要为了远程操作而在不安全的场所让电脑一直解锁。
- Pocket 先请求 ChatGPT 提供辅助功能信息，用 codex://threads 打开对应的对话 ID 或新建项目路径。首次打开已有对话只包含对话 ID。1.6.3 在新建时同时提交目录和能够唯一匹配的本机项目编号。若桌面端没有保存新建页路径，Pocket 必须先收到系统对打开链接的确认，并核对登录账号、项目编号和主目录。已有对话必须匹配当前对话 ID。它会只读核对当前账号的对话路由或所选项目，在前台窗口查找空白消息输入框，再将手机上的图片和文字依次通过剪贴板粘贴到 ChatGPT。1.6.1 在辅助功能无法读出内容时，会在已定位的编辑框里尝试全选、复制，核对新的剪贴板内容和手机正文。提交前再次核对窗口、焦点、目标和正文。1.6.2 在输入框失焦时还会检查窗口下部的辅助功能元素，核对编辑框的完整内容再恢复焦点，不按固定坐标点击。识别到输入框附近的发送按钮时优先等待其可用后点击，未找到时使用回车。点击后不会再自动按回车。剪贴板未被其他程序改动时尝试恢复原内容。剪贴板管理器和系统通用剪贴板可能记录临时内容。正文首尾空白会被去除。
- 如果已打开正确的已有对话、尚未执行粘贴，却没找到或无法聚焦输入框，短纯文字消息会尝试用本机 codex:// 链接让 ChatGPT 直接预填正文。该链接交给本机 ChatGPT，不通过手机浏览器打开。系统或应用可能记录链接正文。此方式不用于新建对话、超长正文或图片，也不会在粘贴或按回车后重试。预填后仍需核对原窗口、当前对话和完整正文，确认不了就不按回车。若正文已在 Mac 输入框中，请先核对，避免手机再次提交。
- 点击发送会立即显示消息气泡、清空编辑框并将发送键变灰。“Mac 已请求发送”表示 Pocket 已请求点击发送或按回车，“已发送”表示对应用户消息已出现在本地历史。等待 Codex 回复期间不会再次提交。明确发送失败时会在当前页面恢复草稿。手机气泡和 Mac 窗口底部会显示进度，1.6.2 会显示实际请求的动作，超过 12 秒仍未确认会提示检查草稿。请勿重复提交。Mac 窗口和本机检查命令可查看最近一次发送的状态。只在 ~/Library/Application Support/PocketCodex/last-send.txt 保留这次的操作步骤和时间，正常退出或重新启动时清空。没有对话 ID、正文、图片或配对凭据。
- 网络中断时只查询原请求的回执，不会自动重发。回执在 Mac 内存中保留约 30 分钟，退出 Pocket 后失效。手机在同一标签页刷新时通过请求编号恢复跟踪，不在浏览器存储中保存指令正文。若长时间未确认，先查看 Mac 或最近对话，30 秒后可选“已核对历史，停止跟踪”。该操作不能撤回任务。若 Mac 留有旧版 Pocket- 开头的定位文字，只清除它，不要手动按回车。运行中对话需等本轮结束。工具授权和需要人工操作的弹窗仍需在 Mac 处理。
- 每台 Mac 对应这台机器上当前系统用户的本地 Codex 库。切换 ChatGPT 账号不会隔离或清空历史。程序只读访问默认目录 ~/.codex 中的 state_5.sqlite、thread_history_1.sqlite 和 .codex-global-state.sqlite，仅兼容相同表结构的版本。桌面应用升级后数据库、深层链接或输入框的辅助功能行为可能发生变化。

## 发送与查看图片

- 点输入框左侧的图片按钮选择照片或拍照，也可以把截图粘贴到输入框。每条最多 4 张，每张原文件不超过 30 MB。可单独发图或配上文字。点缩略图可预览，点 × 可移除。手机发送前会把图片长边限制在 1920 像素，转换为静态 JPEG，透明区域变白。需要原图、动图、透明背景时请在 Mac 处理。
- 如果未能核对附件或输入框，Pocket 会停止发送并保留手机当前页面的草稿。请先检查 Mac 上是否已有图片或旧的 Pocket- 标记，清理残留后再试。刷新或退出网页会清空尚未发送的本地图片草稿。
- 对话中点图片可看大图，预览长边最多 2560 像素。支持 Codex 内嵌图片、仍保存在本机临时目录的 Codex 剪贴板图片、附件目录中的图片和保留了生成结果的生成图。不会读取聊天正文中提到的任意路径，不加载外部图片链接。系统清理过的文件或不支持的来源可能显示为已失效。

## 连接与撤销

- 本机仅监听 127.0.0.1:18731，使用 [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) 在私网提供 HTTPS，默认端口为 8443。不使用 Funnel 或公网端口转发。若所选端口已有 Tailscale Serve 配置会停止连接。需能运行 Tailscale CLI，并有管理 Serve 的权限。
- 默认端口被占用时，按上面的[配置示例](#两台电脑的配置示例)改用 8444。
- 安装在系统「应用程序」里的版本可运行 `/Applications/Pocket.app/Contents/MacOS/Pocket --check`。若安装在个人目录，改用 `~/Applications/Pocket.app/Contents/MacOS/Pocket --check`。增加 `--projects` 可在不打开链接的情况下模拟项目校验，只显示目录数、能解析的编号数及匹配数量。若看到 routes=false，请在 Mac 打开最新版 ChatGPT 的 Codex 对话。缺少目标对话记录时仅开放阅读。检查不会显示对话内容。
- 首次签发证书可能需要稍等。域名打不开时检查手机 Tailscale 是否已连接、DNS 是否生效、网络访问规则是否允许访问该 Mac 的 TCP 8443，以及其他 VPN 或 DNS 工具是否冲突。可在 Mac 点击“本机预览”区分网页问题和私网连接问题。请使用窗口给出的完整域名，勿用 IP 替代 HTTPS 域名。
- 成功配对的浏览器能读该 Mac 的本地 Codex 历史，并在授权后以本机 Codex 权限发送指令。不要分享二维码、配对码或浏览器登录状态。配对有效期为 365 天，使用期间每天最多自动续期一次。旧版未过期的配对会在下次连接时自动升级。浏览器保存 HttpOnly 会话 Cookie，Mac 只保存凭据摘要和过期时间，位于 ~/Library/Application Support/PocketCodex/devices.json。
- 手机点机器名 → 取消本机配对，仅退出当前浏览器对这台 Mac 的访问。手机丢失时在各台 Mac 点“撤销所有配对”。关闭 Pocket 窗口仍可使用，⌘Q 退出并停止网页服务。重启电脑后需重新打开 Pocket，也可以自行添加到登录项。

### 已登录 Tailscale，仍没有二维码

1. 先确认桌面版 Tailscale 已连接，手机也在同一网络。退出并重新打开 Pocket。
2. 如果使用的是安装在 `/Applications` 的独立版 Tailscale，可在终端运行 `/Applications/Tailscale.app/Contents/MacOS/Tailscale status`，确认能看到自己的设备。请勿公开粘贴命令输出。
3. 若终端能正常连接、Pocket 仍未启动服务，可以先按 ⌘Q 退出 Pocket，再试一次 `open --env TAILSCALE_BE_CLI=1 /Applications/Pocket.app`。请使用实际安装路径。此项只影响本次启动。
4. 查看 Pocket 窗口中的错误信息。端口被占用时，请先确认用途，避免关闭其他应用的服务。

## 构建与测试

进入 Pocket 源码目录，装好 Xcode Command Line Tools 后运行 `bash build.sh`。构建结果是 dist/Pocket.app 和 dist/Pocket.zip。重新构建或更换副本后可能要重新授予辅助功能权限。

测试需要 Python 3、Node.js、playwright-core 和本机 Google Chrome。在仓库根目录安装仅供测试使用的依赖并运行测试。

```sh
npm install --prefix .build/test-deps --no-save --package-lock=false playwright-core
NODE_PATH="$PWD/.build/test-deps/node_modules" bash Tests/run.sh
```

脚本使用 .build/fixture 下的模拟数据库、独立端口 18732 和模拟桌面输入，覆盖配对、旧版迁移、重开浏览器、网络中断后自动重连、撤销、权限校验、输入框匹配、图片收发和预览、翻页、新建、续聊和退出。它无法验证真实 ChatGPT 的辅助功能和手机网络。

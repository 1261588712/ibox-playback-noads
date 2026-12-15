# iBoxPlaybackNoAds 构建与测试结果

- 仓库：[1261588712/ibox-playback-noads](https://github.com/1261588712/ibox-playback-noads)
- 成功运行：[GitHub Actions #2](https://github.com/1261588712/ibox-playback-noads/actions/runs/49652157594)
- 构建提交：`8c9a69c75bf8cf3703f4a4aa5b84eb8ff709fddb`
- 编译环境：GitHub-hosted `macos-15-intel`，iOS SDK 18.5；交叉编译目标 `arm64 / iOS 15.0`。
- 动态库：`iBoxPlaybackNoAds.dylib`，69,584 字节。
- SHA-256：`ff1d9235afda374af8f0fb9aea79bf83df3b9d0bcca8ea5296c97c3a0d4061a1`
- 云端产物：[下载 ZIP](https://github.com/1261588712/ibox-playback-noads/actions/runs/49652157594/artifacts/16931577744)（GitHub 标注保留至 2026-12-22）。

## 已完成且通过

1. Apple Clang 编译；警告按错误处理。
2. 原生模拟类测试：原返回值、正确安装 Hook、重复安装、错误类型/错误实现拒绝、继承方法保护、恢复原实现。
3. 样本身份解析测试：正确身份接受，空指针、错误 UUID、错误架构、过短代码段与错误命令长度拒绝。
4. macOS 非目标宿主动态加载冒烟测试：构造函数执行，因身份不匹配跳过，宿主返回值不变。
5. iOS 动态库 ARM64 架构及 ad-hoc 签名检查。
6. 下载 ZIP 与 GitHub 产物摘要一致；库文件 SHA-256 与云端清单一致。
7. 本地读取 Mach-O：最低版本 iOS 15.0，存在一个紧凑初始化入口，13 个代码页 SHA-256 全部匹配。仅链接 Apple 系统库。
8. 本次原 IPA 的 SHA-256、主程序 UUID、目标方法原始字节与播放条件分支静态校验通过。
9. 旧的 ARM64 runner 排队任务已取消，未继续等待或重复消耗 runner。

## 没有完成，不能当作已验证

- 没有连接或操作用户的 iPhone 13 Pro。
- 没有执行真实 iOS 注入、安装、启动与播放测试。
- 没有验证广告服务器、外部片源、所有剧集入口或真实去广告效果。
- macOS 模拟测试通过不等于 iOS 真机可用；产物为实验版。
- 当前只针对本次 iBox 2.5.1 / build 1 样本，不是通用去广告库；不承诺去掉开屏、横幅、片源自带广告。

## 真机测试与回退

保留原 IPA、备份重要应用数据，先只注入这一份库。测试直接点播、下一集、退出重进、切换前后台；区分应用弹窗与视频流本身的广告。若闪退或仍要求看广告，提供崩溃日志/提示截图，不要提交账号凭据。回退时恢复未注入原包，数据保留与否取决于安装工具，不能保证。

TrollStore 安装与 IPA 注入不是同一个步骤；此处提供动态库，不含修改后的 IPA。

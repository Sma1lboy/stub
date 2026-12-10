# 反馈、更新和发版

仓库按 `Sma1lboy/stub` 写的：`Stub/Info.plist` 里的 `SUFeedURL`、`Feedback.repo`、`relay/wrangler.toml`、`scripts/release.sh` 里的下载地址都用这个名字，换名字要一起改。

## 用户反馈怎么变成 issue

设置里写一段话点「发送」，App 把文字、截图（PNG，base64）、版本号和 macOS 版本 POST 给 `Info.plist` 里 `StubFeedbackURL` 指向的 `https://stub-feedback.sma1lboy.me/feedback`。这是 `relay/worker.mjs`，一个 Cloudflare Worker，只做一件事：把反馈存进 Cloudflare KV（`fb:<id>` 是文字和版本，`shot:<id>` 是截图），回 202。不公开，不碰 GitHub，用户不需要任何账号。

所有反馈只在这一个地方，轮询它就行：

```sh
T=$(security find-generic-password -a stub-feedback -s stub-feedback-read -w)   # 读取 token，在登录钥匙串里
curl -s -H "Authorization: Bearer $T" "https://stub-feedback.sma1lboy.me/feedback?after=<上次最后一条的 id>"
curl -s -H "Authorization: Bearer $T" -o shot.png "https://stub-feedback.sma1lboy.me/shot/<id>.png"
```

id 以 UTC 时间开头，按到达顺序排；`after` 就是游标，记住上次看到的最后一个 id，下次从它之后取，一次最多 100 条。不带 token 的读请求一律 404。

中转服务连不上时（断网、被限流），设置里会出现「去 GitHub 提交」：打开预填的 issues/new 页面，截图放进剪贴板。这条路要用户有 GitHub 账号，是公开的。

部署（`CLOUDFLARE_API_TOKEN` 没有 Workers 权限，走 wrangler login）：

```sh
cd relay
env -u CLOUDFLARE_API_TOKEN npx wrangler deploy                       # 绑在 stub-feedback.sma1lboy.me
security find-generic-password -a stub-feedback -s stub-feedback-read -w | env -u CLOUDFLARE_API_TOKEN npx wrangler secret put READ_TOKEN
```

每个 IP 每分钟最多发 5 条；文字最长 5000 字，截图最大约 5 MB，只收 PNG。测试：`node --test relay/worker.test.mjs`。

## 自动更新

用 Sparkle 2（SPM 引入，版本在 `project.yml`）。设置里有「自动检查更新」开关和「立即检查」，App 菜单里有「检查更新…」。测试和 `-demo` 启动时不启动更新器，不联网。

`SUFeedURL` 是 `https://github.com/Sma1lboy/stub/releases/latest/download/appcast.xml`：每次发版把 appcast.xml 作为附件传到 GitHub Release 上，这个地址永远跳到最新一版的那份，不需要 Pages。appcast 里只有当前这一版，Sparkle 只看最新的一条，所以够用；以后要增量更新（delta）或者在更新窗口里显示历史版本说明，再改成保留历史的 appcast。

更新包用 EdDSA 签名。私钥在登录钥匙串里，账户名 `stub-sparkle`（和 yap 的 `yap-sparkle` 分开），公钥写在 `Stub/Info.plist` 的 `SUPublicEDKey`。私钥丢了，已经装上的 App 就再也收不到更新，所以导出一份放进密码管理器：

```sh
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account stub-sparkle -x stub-sparkle.key
```

App 是沙盒的，为 Sparkle 和反馈多开了这些权限：

- `com.apple.security.network.client`：读 appcast、下载更新包、发反馈。有了它，Sparkle 不需要再开下载用的 XPC 服务。
- `com.apple.security.temporary-exception.mach-lookup.global-name`，值为 `<bundle id>-spks` 和 `<bundle id>-spki`：沙盒 App 不能自己替换自己，Sparkle 通过它自带的 Installer XPC 服务装更新，这两个是 App 和安装器通信用的 mach 服务名。配套的 `SUEnableInstallerLauncherService` 写在 `Info.plist` 里。

Sparkle 框架里的 Installer.xpc、Downloader.xpc、Autoupdate、Updater.app 出厂是 ad-hoc 签名，公证会拒绝。`scripts/build.sh` 拷贝完会从里往外用 Developer ID 重签一遍。

## 发版

推一个 `vX.Y.Z` 标签，`.github/workflows/release.yml` 会依次跑测试、Developer ID 签名构建、公证、staple、生成并签名 appcast，最后建 GitHub Release，附件是 `Stub-X.Y.Z.zip` 和 `appcast.xml`。版本号取标签，构建号取 `git rev-list --count HEAD`（Sparkle 比的是构建号，必须一直变大）。

这个 workflow 要用 `release` environment 上的这些 secret，建议把这个 environment 限制成只有 `v*` 标签能用：

| secret | 内容 |
| --- | --- |
| `MAC_CERT_P12` | Developer ID Application 证书导出的 .p12，base64 |
| `MAC_CERT_PASSWORD` | 这个 .p12 的密码 |
| `ASC_KEY_P8` / `ASC_KEY_ID` / `ASC_ISSUER_ID` | App Store Connect API key，公证用 |
| `SPARKLE_ED_KEY` | 上面 `generate_keys -x` 导出的私钥那一行 |

在本机发版也是同一个脚本，公证用钥匙串里的 notarytool profile（默认名 `stub-notary`，用 `xcrun notarytool store-credentials stub-notary` 建），appcast 用钥匙串里的 `stub-sparkle`：

```sh
scripts/release.sh 1.1.0 "$(git rev-list --count HEAD)"   # 产物在 dist/release/
SKIP_NOTARIZE=1 scripts/release.sh 1.1.0 99               # 不公证，只走一遍流程
```

## PR 检查

`.github/workflows/ci.yml` 在每个 PR 和 main 上跑：用 `strings.tsv` 重新生成文案目录、和提交的对比，再跑 `check-i18n.py`，再跑中转服务的测试，最后跑 `xcodebuild test`。runner 上没有 Developer ID 证书，所以 ad-hoc 签名，并换成 `me.sma1lboy.stub.ci` 这个 bundle id：同一个 bundle id 换了签名去开已有的沙盒容器，测试宿主会卡在沙盒初始化，在开发机上照抄这行命令时会撞上。

## 反馈和 issue 分拣

分拣 routine 每轮先轮询上面的反馈接口（游标存在 `$AUTOPILOT_DATA/feedback-cursor`），值得做的整理成 issue 或直接派任务，issue 里只写问题本身，不贴用户原话和截图；再处理 GitHub 上别人直接提的 issue。

和 rove、Bowl 用同一套：`~/.rove/ops/scripts/rove_autopilot.py` 按 `AUTOPILOT_DATA` 目录里的 `repo.json` 决定管哪个仓库，`pending` 列出没处理的 issue，分拣 routine 按 `~/.rove/ops/skills/software-development/rove-triage/SKILL.md` 给每个 issue 回复、关掉或派一个任务去修，修好的 PR 再由 CI 和 PR 跟进 routine 接手。仓库建好以后，在本机执行：

```sh
d=~/.rove/ops/data/stub-autopilot; mkdir -p $d
printf '{"slug": "Sma1lboy/stub", "dir": "%s", "label": "stub", "changesets": false}\n' "$PWD" > $d/repo.json   # 在 stub 仓库根目录执行
echo '{"mode": "dry", "max_active": 1, "max_pr_active": 1, "denied_paths": [".github/workflows/**", "project.yml", "Stub/Stub.entitlements", "Stub/Info.plist"]}' > $d/config.json
rove api routine-create --repo ~/i/stub --name "Stub · issue 分拣" --schedule "*/30 * * * *" \
  --model claude-opus-5-5 --notify --persistent-session --new-conversation \
  --precheck "AUTOPILOT_DATA=$d /opt/homebrew/bin/python3 ~/.rove/ops/scripts/rove_autopilot.py pending | grep -q ." \
  --prompt-file docs/triage-routine.md
```

`mode: dry` 时只记录决定不动 GitHub，看几轮日志（`$d/log.jsonl`）没问题再改成 `live`。`denied_paths` 里的文件管签名、权限和发版，自动派出去的任务不许碰。

# UBAA Premium 的 Android 发布

[增强仓库](https://github.com/StuHelper/UBAA-Premium)只发布 `arm64-v8a` Android APK。应用名为 UBAA Premium，黑金图标只显示 UBAA。正式包 `cn.edu.ubaa.premium`、调试包 `cn.edu.ubaa.premium.debug` 和普通版 `cn.edu.ubaa` 可以同时安装，登录状态和本地数据各自独立。

## 同步上游更新

`origin` 指向[上游仓库](https://github.com/BUAASubnet/UBAA)，`premium` 指向[增强仓库](https://github.com/StuHelper/UBAA-Premium)。两个仓库的同名标签可能指向不同提交，拉取时使用 `--no-tags`。日常开发和同步先进入增强仓库的 `dev`，发布时再把 `main` 快进到已验证的提交。

| 本地分支 | 跟踪分支 | 用途 |
|---|---|---|
| `premium-dev` | `premium/dev` | 日常开发、审核和合入上游更新 |
| `premium-main` | `premium/main` | 只发布已验证的提交 |

### 固定上游快照

以下以 `2.4.0+2401` 为例。确认工作区干净，核对上游提交、版本和增强仓库已有的分支。

```bash
git status --short --branch
git fetch --no-tags origin dev
git fetch --no-tags premium
git log -1 --oneline origin/dev
git show origin/dev:version.toml
git branch -a --list '*upstream/dev-2.4.0' '*sync/premium-2.4.0'
```

若已有 `premium/upstream/dev-2.4.0`，直接复用该快照。若本地还没有对应分支，用 `git branch --no-track upstream/dev-2.4.0 premium/upstream/dev-2.4.0` 创建。若本地与远端快照不一致，先停止并核对提交。不要随 `origin/dev` 移动已推送的快照。

仅在首次创建快照时执行以下命令。`check-fast` 检查当前 `HEAD`，因此先切到快照分支，再以快照与 `premium/dev` 的共同祖先为基准，检查本次引入的上游改动。直接用 `origin/dev` 作基准会得到空差异。

```bash
git switch --no-track -c upstream/dev-2.4.0 origin/dev &&
  base=$(git merge-base HEAD premium/dev) &&
  just check-fast push --base "$base" &&
  git push premium HEAD:refs/heads/upstream/dev-2.4.0
```

### 迁移和审核增强功能

首次迁移时，先查看增强版自共同祖先以来的改动，再从固定快照创建 `sync/premium-2.4.0`。对于上游大幅重构的版本，用 `-s ours` 把旧 `premium/dev` 作为第二个父提交，保留两边历史和上游文件树。**这个合并本身不会带入任何增强功能。** 若迁移分支已推送，跳过这一步，在已有分支上追加提交，不改写历史。

```bash
git diff --stat upstream/dev-2.4.0...premium/dev
git switch -c sync/premium-2.4.0 upstream/dev-2.4.0 &&
  git merge --no-ff -s ours premium/dev -m "merge(premium): 保留旧增强版历史，以 2.4.0 上游快照为迁移起点"
```

在迁移分支上按模块迁移、测试并提交增强功能。推送前先对照上游快照审核增强功能，再以合入目标 `premium/dev` 为基准执行快检。

```bash
git switch sync/premium-2.4.0 &&
  git diff --stat upstream/dev-2.4.0...HEAD &&
  just check-fast push --base premium/dev &&
  git push premium HEAD:refs/heads/sync/premium-2.4.0
```

合并前分别人工审核两份差异。

1. 在增强仓库的 [Compare](https://github.com/StuHelper/UBAA-Premium/compare/upstream/dev-2.4.0...sync/premium-2.4.0) 中，以 `upstream/dev-2.4.0` 为基准，逐项核对迁移后的增强功能、品牌和独立发布配置。
2. 从 `sync/premium-2.4.0` 向增强仓库的 [dev 创建 Draft PR](https://github.com/StuHelper/UBAA-Premium/compare/dev...sync/premium-2.4.0?expand=1)，核对相对旧增强版的完整变更。确认目标仓库为 `StuHelper/UBAA-Premium`。等待[开发检查](../../.github/workflows/dev.yml)通过，人工审核后再转为正式 PR，选择 **Create a merge commit** 保留双方历史。不要压缩、变基或强制覆盖 `dev`。

## 快进发布分支

确认 `premium/dev` 上的发布候选提交已通过验证，核对提交哈希后再快进 `premium-main`。若分支已分叉或提交与验收记录不同，先回到开发分支核对变更并重新验证。[夜间完整验收](../../.github/workflows/dev-nightly.yml)从默认分支触发，复用增强仓库自身 `dev` 的工作流。

```bash
git fetch --no-tags premium &&
  git switch premium-dev &&
  git merge --ff-only premium/dev &&
  git log -1 --oneline
```

确认提交无误后执行快进和推送。

```bash
git switch premium-main &&
  git merge --ff-only premium/main &&
  git merge --ff-only premium-dev &&
  test "$(git rev-parse HEAD)" = "$(git rev-parse premium/dev)" &&
  just check-fast push --base premium/main &&
  git push premium HEAD:refs/heads/main &&
  git switch premium-dev
```

## 发布 APK

更新许可证或第三方声明后，执行 `python3 scripts/release/premium_notices.py`，将随包离线副本一并提交。通过“关于 → 用户协议与风险承担声明”可离线查阅项目许可及第三方声明。发布前核对原生依赖、模型、字体等材料的许可及对应源码是否齐备，另行补齐未包含在本仓库的分发义务。

发布说明按实际构建提交给出源码归档、构建说明、风险告知及许可链接。请保持源码在提供 APK 的整个期间可免费获取。自行分发调试包或修改版时，也要向接收者提供该构建对应的源码和适用法律声明。其他构建者可用自己的签名证书及不同包名安装，不能用新证书覆盖原签名版本。对应源码不包含项目的签名私钥、账号和本机配置。

1. 打开 [UBAA Premium · 发布 APK](https://github.com/StuHelper/UBAA-Premium/actions/workflows/premium-apk.yml)，点击 **Run workflow**，选择 `main`。默认发布到 GitHub 并分发到北航云盘。取消 `publish` 只生成签名产物，即使勾选了 `bhpan` 也不会登录云盘。取消 `bhpan` 则仅发布到 GitHub，客户端不会获得该版的自动更新信息。
2. 成功后从 [最新 Release](https://github.com/StuHelper/UBAA-Premium/releases/latest) 下载以 `-arm64-v8a.apk` 结尾的安装包，仅适用于支持 64 位 ARM 应用的系统。试构建时从本次运行的 `UBAA-Premium-…` 产物下载，签名产物保留 14 天。`unsigned-apk-…` 是签名前的中间文件，不能直接安装。
3. 更新时直接安装新版 Premium APK。工作流不上传商店或普通版下载页，Premium 不使用普通版的应用服务。

每个版本首次发布时沿用 [version.toml](../../version.toml) 的版本和构建号，例如 `2.4.0`、`2401`，对应标签 `v2.4.0`。同一版本再次发布时，应用版本保持不变，标签追加 `-r1`、`-r2`，构建号相应递增。同步到新版本后按新版本重新计算。

## 北航云盘和应用内更新

发布时使用专用个人库的 `UBAA-Premium/v<版本>/<构建号>/`。例如 `v2.4.2` 的签名包保存为 `UBAA-Premium/v2.4.2/2420/UBAA-Premium-2.4.2-arm64-v8a.apk`。修订版沿用版本目录，使用新构建号。**仅在此目录存放允许公开的正式包。持有链接的人可浏览和下载整个 UBAA-Premium 目录。**

- 在 GitHub 的 `premium-bhpan` 环境中仅允许 `main` 分支部署。使用北航云盘网页上方的独立账号密码入口。将该入口的专用账号和密码分别保存为 `PREMIUM_BHPAN_USERNAME` 与 `PREMIUM_BHPAN_PASSWORD`。只有上传步骤读取它们，签名、安装验证及更新说明作业均不读取。会话写入一次性目录，作业结束即清理。
- 发布工具从正式 Release 下载指定附件，核对签名步骤输出的 SHA-256。逐级复用或创建唯一同名目录。已有同名文件必须回读匹配，内容不一致时停止。首次创建免密码的只读分享前检查目录内仅有本次发布文件。已有分享权限不符时停止，不修改权限。
- 云盘上传成功后使用客户端相同的公开下载器重新解析分享并校验整包。通过后才在该 Release 说明中添加分享链接和构建号标记，保留风险提示和对应源码地址。
- GitHub 托管环境需能直连北航云盘并完成独立认证。遇到验证码、网络故障或结果未知时保留原 Release，先核对云盘的文件和分享状态。确认可以继续后，仅在原运行中重跑失败的作业。重新发起完整发布会分配新的修订号。

经维护者授权，可在本机以相同的两个环境变量运行只读检查。使用新建的私有临时目录作为 `UBAA_PUBLISH_STATE`，运行 `cargo run --locked -p ubaa-bhpan-publish -- --premium-check`，结束后清理该目录。此入口只核对登录、个人库及发布目录能否读取，不创建目录、上传或分享。不要把密码填入命令行参数。

从 2.4.2 起，正式 APK 在隐私同意后启动查更。GitHub 提供最新正式发布的标签、构建号、文件名、长度和摘要，北航云盘提供安装包。客户端只选更高构建号的 Premium 包，支持非计费网络预下载、手动重试和系统安装确认。旧版首次升级需先安装带有该功能的版本。

## 独立签名

[工作流](../../.github/workflows/premium-apk.yml)将编译、签名、安装验证、GitHub 发布、云盘归档和更新说明分开执行。只有签名作业使用限于 `main` 的 `premium-android` 环境。环境中保存专用 PKCS#12 文件的 Base64 值 `PREMIUM_ANDROID_KEYSTORE_BASE64` 和密码 `PREMIUM_ANDROID_STORE_PASSWORD`。密钥别名为 `ubaa-premium`。沿用 Premium 首版的独立证书和 APK Signature Scheme v2、v3。签名后校验[公开证书指纹和安装包内容](../../scripts/release/premium_apk.py)，防止误发原版或混入其他架构。

发布前，工作流分别在 Android 11、16、17 的[临时模拟器](../../scripts/release/premium-install.sh)上验证签名包能首次安装。有上一版正式包时，还会从该版本覆盖升级并检查构建号与 ABI。安装验证不启动应用。

Release 只上传签名 APK，校验文件留在构建产物内。手机提示缺少开发者证书或软件包无效时，可将下载文件的 SHA-256 与 GitHub 提供的附件摘要核对。即使大小相同，内容也可能损坏。校验值不一致时重新下载，保留已安装的旧版和本地数据。校验通过但仍无法安装时，记录系统版本及安装错误码。

本机密钥库和密码文件保存在被 Git 忽略的 `.sign/android/premium/`。请单独加密备份，切勿提交或放入构建产物。删除工作目录或执行 `git clean -fdx` 会丢失本地材料。更换签名密钥会影响现有用户升级。

在已按[开发环境与命令](../development/setup-and-commands.md)准备 Android 和固定 Flutter 工具链的 Linux 机器上，可在增强版根目录进行本地首次构建。签名材料仅交给签名步骤。重发时把两个命令中的 `0` 一起换成修订号。

```bash
source scripts/tools/versions.env
export ANDROID_BUILD_TOOLS
python3 scripts/release/premium_apk.py build 0
python3 scripts/release/premium_apk.py sign 0
```

本地成品在 `dist/premium/`，上述命令不会上传任何文件。

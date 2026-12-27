# 墨叶协作约定

默认从最新的 `main` 开发；复现正式版时，以 [GitHub Releases](https://github.com/xulianghhu/Moye/releases) 对应的正式标签和构建提交为准。普通协作者通过 PR 合入。只有仓库所有者明确要求且分支规则允许时，才可直推 `main`。不默认推送、合并、打标签或发版。

## 模块与契约

先读[架构](docs/architecture.md)、[接口](docs/api.md)和[排版](docs/typography.md)。跨层变更先协调字段、单位、索引、ABI 和依赖，同步修改调用方、规范和回归用例。

| 目录 | 职责 |
| --- | --- |
| `engine/crates/` | `moye-model` 定义共享模型，`moye-layout` 负责竖排分页，`moye-import` / `moye-export` 负责读写，`moye-edition` 负责旧书保版，`moye-bridge` / `moye-cli` 提供原生桥和命令行。 |
| `app/` | `lib/` 管理 Dart 绑定、交互与绘制，各平台目录负责原生宿主；`app/test/` 放 Flutter 测试，`app/tool/` 制备资源并集成原生桥。 |
| `tests/`、`benchmarks/` | 独立的 Python C ABI 回归、文件与命令行验收、对照夹具及长书基准。 |
| `resources/`、`tools/` | 字库、纹理、图标、许可和样稿；根目录 `tools/` 用于重制资源，不是日常构建入口。 |

`engine/crates/*` 自动加入工作区。新包按需在自身清单中使用 `moye-model.workspace = true` 等共享依赖，不建空目录占位。引入依赖时说明原因，协调更新 `engine/Cargo.toml` 和 `engine/Cargo.lock`；尚未合锁可先在本地解析，提交前用锁文件复验，不顺带升级无关依赖。

## 按改动范围验证

行为变更在所属 crate 或 `app/test/` 补针对性用例。跨层改动合并执行相关检查；命令和环境见 [README](README.md#运行测试) 与[验收说明](docs/testing.md)。

- **Rust**：在 `engine/` 执行 `cargo fmt --all -- --check` 和 `cargo test --workspace --locked`。
- **C ABI 或 Flutter**：先从根目录执行 `cargo build --manifest-path engine/Cargo.toml --release --locked -p moye-bridge`，避免加载旧桥。接口变更再运行 `python3 -m unittest discover -s tests -v`，按需另跑文件、排版或长书验收。
- **Flutter**：在 `app/` 依次运行 `dart tool/prepare.dart`、`flutter pub get --enforce-lockfile`、`dart format --output=none --set-exit-if-changed lib test tool`、`flutter analyze --no-pub` 和 `flutter test --no-pub`。
- **原生宿主、资源或打包**：构建受影响平台，检查桥、资源、许可和程序入口；macOS 按需跑 `RunnerTests`。PR 的 [Test Moye](.github/workflows/test.yml) 回归与 [Build Moye](.github/workflows/build-app.yml) 五端构建分开，均不等于实机验收。
- **仅文档**：核对版本、操作、链接、锚点和图示，运行 `git diff --check`，无需本地跑全套程序测试。

## 文档与发布

新增或修改功能时，必须在同一变更中更新[使用手册](docs/user-guide.md)，按需说明入口、用法、默认值、平台与版本限制，并更新相关图示。只改 README 或更新日志不能代替手册。正式版与开发版（含试用版）分列，不将未发布功能写成正式版已有功能。

成品统一放在根目录 `dist/`，不覆盖旧包。构建产物、工具链、下载缓存和个人配置不入库。按[发布流程](README.md#打包与发布)记录构建提交、实测范围、签名和平台限制，未实机验证的端不标为已支持。发布后回读正式标签、下载和摘要，同步核对 README、[更新日志](CHANGELOG.md)及使用手册的版本、构建号、入口和限制。

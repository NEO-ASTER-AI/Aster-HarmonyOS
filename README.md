# Aster HarmonyOS

Aster 的原生 HarmonyOS 客户端，使用 Stage 模型、ArkUI 和 ArkTS。Server、Desktop、Relay 与共享 Rust 协议保留在 [NEO-ASTER-AI/Aster](https://github.com/NEO-ASTER-AI/Aster)，本仓库不包含 Agent 执行内核。

## 构建与验证

原生工程位于 `apps/harmony`。OpenHarmony API 23 的独立构建需要 Linux x86_64、Node 26、JDK、curl、tar 和 unzip：

```sh
python3 scripts/open-harmony.py
```

脚本校验固定 SDK 和构建工具摘要，在临时目录编译 HAP、检查深链路由与组件，并验证临时签名及篡改拒绝。产物为 `target/open-harmony/Aster-OpenHarmony-23-unsigned.hap`。发布签名要求见 [SIGNING](docs/SIGNING.md)。

## 协议联调

```sh
git clone https://github.com/NEO-ASTER-AI/Aster .aster-core
cargo build --manifest-path .aster-core/Cargo.toml --locked -p aster-server
mkdir -p target/debug
cp .aster-core/target/debug/aster-server target/debug/aster-server
node tests/harmony-contract.mjs
```

合约测试执行实际 ArkTS 传输代码，仅以 Node 替换 NetworkKit；它不能代替 ArkUI 真机、商业 HarmonyOS SDK、系统推送或硬件密钥验收。

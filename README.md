# 琉璃TV 订阅源（产物仓库）

本仓库**只放构建产物**，不放配方：上游抓取、筛选、同名合并、分类拆分的种子与脚本在私有仓库
`Modet80593/liuli-src`。公开仓库里没有明文清单、没有构建脚本，因此被整仓复制也拿不到可重建的内容。

GitHub Actions 每 6 小时（cron `13 */6 * * *`）在本仓库跑一次构建：检出私有配方 → 生成加密产物 →
回写配方里的台标清单变化 → 把产物提交到本仓库。

---

## 一、订阅地址（App 内置，无需手动改）

| 用途 | 地址 |
|---|---|
| 广东移动 | `https://raw.githubusercontent.com/Modet80593/liuli-sub/main/sources/mobile.dat` |
| 广东联通 | `https://raw.githubusercontent.com/Modet80593/liuli-sub/main/sources/unicom.dat` |
| 通用兜底 | `https://raw.githubusercontent.com/Modet80593/liuli-sub/main/sources/backup.dat` |
| 台标索引 | `https://raw.githubusercontent.com/Modet80593/liuli-sub/main/logo_index.txt` |

`.dat` 是 XOR 加密后的 M3U（掩码只存在构建环境的 Secret `SRC_MASK` 与 App 里），
不是给人直接打开的文本；App 运行时解密。

## 二、目录

- `sources/*.dat` — 加密订阅产物（每 6 小时重生成）
- `logo_index.txt` — 台标索引（频道名 → 台标地址）
- `logos/gen/` — 构建期生成的文字台标图
- `.github/workflows/` — `update-sources`（构建）、`keepalive`（防 60 天无活动停用定时任务）
- `.keepalive` — 心跳时间戳

## 三、维护说明

- 改种子、改筛选规则、改 `config.json` → 去私有仓库 `liuli-src`，改在这里不生效。
- 构建依赖 Secret：`SRC_MASK`（加密掩码）、`LIULI_SRC_TOKEN`（读私有仓库的令牌，需 `repo` 权限）。
- 令牌失效会让构建静默失败：`update-sources` 失败会自动开 `ci-failure` issue，成功一次会自动关闭。
- 本仓库历史在 2026-12-16 压平重推过：旧提交（含明文 `mobile.txt` / `unicom.txt` / `backup.txt`）已不存在。

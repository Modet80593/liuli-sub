#!/data/data/com.termux/files/usr/bin/bash
# 琉璃TV 手机抓源 · 一键恢复
#
# 用途：手机这边只要还剩下 Termux 这一个 App，跑这一条命令就能把整条链路装回来：
#   装依赖 → 对齐仓库 → 装定时器（crond + JobScheduler 双保险）→ 立刻跑一轮 → 打印结果
#
# 跑法（Termux 里粘贴，复制粘贴会自动带走换行）：
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/Modet80593/liuli-sub/main/boot/onekey.sh)"
#   （liuli-src 是私有仓，raw 地址对未登录访问一律 404，别再拿它当入口；liuli-sub 是公开仓。
#     国内直连 raw 常被 reset 时换镜像：
#       curl -fsSL https://cdn.jsdelivr.net/gh/Modet80593/liuli-sub@main/boot/onekey.sh | bash
#       curl -fsSL https://ghproxy.net/https://raw.githubusercontent.com/Modet80593/liuli-sub/main/boot/onekey.sh | bash )
# 仓库已经在手机上（~/liuli-src 存在）时也可以直接：
#   bash ~/liuli-src/scripts/boot/onekey.sh
#
# 幂等：反复跑不会重复装、不会重复提交；某一环失败只跳过那一环，不中断后面的步骤。
# 全程只做两件事：把配置文件摆好、把定时器打开。真正抓源跑的是 scripts/boot/run.sh。

set -u
REPO="$HOME/liuli-src"
KEY="$HOME/.ssh/id_liulisub"
LOG="$REPO/run.log"

say() { printf '%s\n' "$*"; }
hr() { printf '%s\n' "-----"; }

if [ ! -d /data/data/com.termux ]; then
  say "!! 这个脚本只能在 Termux 里跑（当前不像 Termux 环境）"
  exit 1
fi

export PATH=/data/data/com.termux/files/usr/bin:/data/data/com.termux/files/usr/bin/applets:$PATH

say "琉璃TV 手机抓源一键恢复  $(date '+%F %T')"
say "机型：$(getprop ro.product.model 2>/dev/null)  Android $(getprop ro.build.version.release 2>/dev/null)"
hr

# ---------- 1. 依赖 ----------
say "1/7 装依赖（缺什么装什么，已装的会跳过）"
PKGS="python git openssh ffmpeg termux-api cronie"
for p in $PKGS; do
  if ! command -v "$(case $p in python) echo python3;; openssh) echo ssh;; cronie) echo crond;; *) echo "$p";; esac)" >/dev/null 2>&1; then
    say "  安装 $p ..."
    pkg install -y "$p" >/dev/null 2>&1 || say "  [warn] $p 安装失败（继续）"
  fi
done
command -v python3 >/dev/null 2>&1 || { say "!! 没有 python3，后面的抓源跑不了，请先联网重跑本脚本"; exit 1; }
command -v ffprobe >/dev/null 2>&1 || say "  [warn] 没有 ffprobe：编码体检会跳过（测速仍可跑）"

# ---------- 2. 仓库 ----------
say "2/7 对齐 liuli-src 仓库"
if [ ! -d "$REPO/.git" ]; then
  say "  手机上还没有仓库，克隆 git@github.com:Modet80593/liuli-src.git"
  if [ ! -f "$KEY" ]; then
    say "  !! 缺少部署密钥 $KEY"
    say "     先把这个密钥放回来（或用 scp 从电脑传 id_liulisub 到 ~/.ssh/ 并 chmod 600），再重跑本脚本"
    exit 1
  fi
  git -c core.sshCommand="ssh -F /dev/null -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new" \
      clone -q git@github.com:Modet80593/liuli-src.git "$REPO" || { say "  !! 克隆失败（先确认手机能上网、密钥有权限）"; exit 1; }
else
  # rebase.autoStash：手机上常年有 .done.* / run.log 这类未跟踪或改过的本地文件，
  # 不自动 stash 时 pull 会直接报「本地有改动」，随后整轮抓源被跳过——历史上就是这么静默停掉的。
  #
  # 但 seed/speed.json 与 seed/daily/ 是**跟踪文件**，手机每跑一轮就把它们整份重写：
  # 两个人（手机、CI）都改过同一个 1.8MB 的 JSON，autostash 应用回去时必冲突
  # （2026-12-30 实测：CONFLICT (content): Merge conflict in seed/speed.json → 拉取失败）。
  # 这两样都是「本轮探完就重写」的数据，本地那份丢了不影响任何东西，所以拉之前先还原成
  # 仓库版本，让 pull 干净落地；真丢了下一轮探活也会重新生成。
  git -C "$REPO" rebase --abort 2>/dev/null || true
  git -C "$REPO" checkout -- seed/speed.json 2>/dev/null || true
  git -C "$REPO" checkout -- seed/daily 2>/dev/null || true
  # -X theirs：手机侧「本轮刚探出来的数据」比远端旧快照可信，冲突（几乎只发生在
  # seed/speed.json 这种整份重写的文件上）就按本地这份落。不加这个选项时，手机攒下
  # 未推送的 probe(phone-light) 提交会跟远端改动正面撞车，rebase 直接停在半路。
  if git -C "$REPO" -c rebase.autoStash=true pull --rebase -X theirs -q origin main 2>/dev/null; then
    say "  已更新到 $(git -C "$REPO" rev-parse --short HEAD) $(git -C "$REPO" log -1 --format=%s)"
  else
    # 还有别的冲突（比如某次手工改过脚本）就别硬撑：把本地未提交的改动 stash 掉，
    # 直接对齐远端。手机侧唯一不可重建的东西是 .done.* 与 run.log，它们本来就不进仓库。
    say "  [warn] 拉取仍有冲突，改为 stash + 对齐远端"
    git -C "$REPO" rebase --abort 2>/dev/null || true
    git -C "$REPO" stash -u -q 2>/dev/null || true
    git -C "$REPO" fetch -q origin main 2>/dev/null || true
    git -C "$REPO" reset --hard origin/main -q 2>/dev/null \
      && say "  已强制对齐到 $(git -C "$REPO" rev-parse --short HEAD)" \
      || say "  [warn] 对齐失败（网络？），先用手机上的现有版本继续"
    git -C "$REPO" stash drop -q 2>/dev/null || true
  fi
fi

# ---------- 3. 密钥自检 ----------
say "3/7 检查推送权限（没权限就只能测速、不能提交，等于白跑）"
if [ -f "$KEY" ]; then
  chmod 600 "$KEY" 2>/dev/null || true
  out=$(ssh -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new \
        -o ConnectTimeout=12 -T git@github.com 2>&1 | head -2)
  case "$out" in
    *"successfully authenticated"*) say "  密钥可用" ;;
    *) say "  [warn] 密钥自检没通过：$(printf '%s' "$out" | head -1)" ;;
  esac
else
  say "  !! 没有 $KEY，提交会失败；配好密钥再重跑"
fi

# ---------- 4. crontab ----------
say "4/7 装 crontab（04:30 全量 / 16:30 轻量 / 每小时 :07 补跑）"
if [ -f "$REPO/scripts/boot/crontab.txt" ]; then
  crontab "$REPO/scripts/boot/crontab.txt" && say "  crontab 已写入" || say "  [warn] crontab 写入失败"
else
  say "  [warn] 仓库里没有 scripts/boot/crontab.txt，跳过"
fi

# ---------- 5. crond + JobScheduler ----------
say "5/7 起 crond，并登记 JobScheduler 兜底（Termux 被系统清掉时由系统拉起）"
if command -v crond >/dev/null 2>&1; then
  if pgrep -x crond >/dev/null 2>&1; then
    say "  crond 已在跑"
  else
    nohup crond >/dev/null 2>&1 &
    sleep 2
    pgrep -x crond >/dev/null 2>&1 && say "  crond 已启动" || say "  [warn] crond 起不来"
  fi
else
  say "  [warn] 没有 crond 命令，定时器靠 JobScheduler 那条"
fi
if command -v termux-job-scheduler >/dev/null 2>&1 && [ -f "$REPO/scripts/boot/job.sh" ]; then
  chmod +x "$REPO/scripts/boot/job.sh" 2>/dev/null || true
  termux-job-scheduler --script "$REPO/scripts/boot/job.sh" --period-ms 3600000 --persisted true >/dev/null 2>&1 \
    && say "  JobScheduler 已登记（每小时一次）" \
    || say "  [warn] JobScheduler 登记失败（termux-api 没装好？）"
else
  say "  [info] 没有 termux-job-scheduler 或缺 job.sh，只有 crond 一条线"
fi
command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock 2>/dev/null || true

# ---------- 6. 立刻跑一轮 ----------
say "6/7 立刻跑一轮（这一步耗时最长，5~40 分钟，屏幕别关、别手动清 Termux）"
if [ -f "$REPO/scripts/boot/run.sh" ]; then
  ( cd "$REPO" && sh scripts/boot/run.sh catchup ) || say "  [warn] 本轮返回非 0，看下面日志"
else
  say "  !! 仓库里没有 scripts/boot/run.sh"
fi

# ---------- 7. 结果 ----------
say "7/7 结果"
hr
say "本轮日志（末尾 12 行）："
tail -12 "$LOG" 2>/dev/null | sed 's/^/  /' || say "  （没有 run.log）"
hr
say "最近提交："
git -C "$REPO" log -1 --format='  %h %ad %s' --date=format:'%m-%d %H:%M' 2>/dev/null
say "完成标记：$(ls -1t "$REPO"/.done.* 2>/dev/null | head -1 | xargs -r basename || echo '（还没有）')"
hr
say "自检（把这段连同上面一起发回来最有用）："
bash "$REPO/scripts/boot/check.sh" 2>/dev/null | tail -20 | sed 's/^/  /'
say ""
say "跑完了。以后它会自己在 04:30 / 16:30 / 每小时补跑一轮，不用你管；"
say "要是哪天又静默停了，重跑这一条命令即可。"

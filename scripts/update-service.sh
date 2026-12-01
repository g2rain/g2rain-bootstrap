#!/usr/bin/env bash
# update.sh 内部实现；只读取本仓受控格式的 image 行，不解析通用 YAML。
set -euo pipefail
cd "$(dirname "$0")/.."
source ./compose-business.inc
die() { echo "$*" >&2; exit 1; }
service= image= archive= rollback=0
g2rain_parse_business_args "$@"
set -- "${G2RAIN_REMAINING_ARGS[@]}"
while (($#)); do
  case "$1" in
    --service|--image|--archive)
      (($# >= 2)) && [[ -n "$2" && "$2" != --* ]] || die "$1 缺少参数"
      case "$1" in
        --service) [[ -z "$service" ]] || die '仅支持一个服务'; service="$2" ;;
        --image) image="$2" ;;
        --archive) archive="$2" ;;
      esac
      shift 2 ;;
    --rollback) rollback=1; shift ;;
    --help|-h) echo 'update.sh --service NAME [--image IMAGE] [--archive FILE] [--rollback]'; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done
[[ "$service" =~ ^[a-zA-Z0-9_-]+$ ]] || die '必须指定合法 --service'
((!rollback)) || [[ -z "$image$archive" ]] || die '回退不能与镜像或归档参数同时使用'
[[ -f .env && ! -L .env ]] || die '需要已有普通文件 .env'
mkdir -p .deployments
mkdir .deployments/update.lock 2>/dev/null || die '已有更新或遗留锁，请核对状态后处理 .deployments/update.lock'
umask 077
work="$(mktemp -d .deployments/update.XXXXXX)"
cleanup() { rm -f "$work/original" "$work/override.yml" "$work/env"; rmdir "$work"; rmdir .deployments/update.lock; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cp -p .env "$work/original"
set -a
source .env
set +a
paths="$(g2rain_business_yml_paths)" || exit 1
files=(docker-compose.yml)
while IFS= read -r path; do [[ -z "$path" ]] || files+=("$path"); done <<< "$paths"
compose=(docker compose --env-file .env)
for path in "${files[@]}"; do compose+=(-f "$path"); done
services="$("${compose[@]}" config --services)"
grep -Fxq -- "$service" <<< "$services" || die '服务未启用，请配置 BUSINESS_EXTENSIONS 或 --business'
# 只接受仓库现有的两级服务声明、四空格 image 行；其他格式明确拒绝。
expression="$(awk -v target="$service" '
  /^  [a-zA-Z0-9_-]+:$/ { name=$1; sub(/:$/, "", name) }
  /^    image: / && name==target { print $2 }
' "${files[@]}")"
pattern='^\$\{([A-Z][A-Z0-9_]*)(:[-?][^}]*)?\}$'
[[ "$expression" =~ $pattern ]] || die '镜像变量缺失、存在多个定义或格式不支持，拒绝更新'
key="${BASH_REMATCH[1]}"
context="$(docker context show)"
endpoint="$(docker info --format '{{.ID}}')"
record=".deployments/$service.record"
field() { sed -n "s/^$1=//p" "$record"; }
if ((rollback)); then
  [[ -f "$record" ]] || die '没有回退记录'
  [[ "$(field context)" == "$context" && "$(field endpoint)" == "$endpoint" ]] || die 'Docker 目标与记录不一致'
  image="$(field previous)"
  [[ -n "$image" ]] || die '此前没有容器，无法回退'
fi
explicit=0
[[ -z "$image$archive" ]] || explicit=1
if [[ -z "$image" ]]; then image="$("${compose[@]}" config --images "$service")"; fi
[[ "$image" =~ ^[a-zA-Z0-9][a-zA-Z0-9_./:@-]*$ ]] || die '非法或非唯一镜像引用'
if [[ -n "$archive" ]]; then
  [[ -f "$archive" ]] || die '镜像包不存在'
  docker load -i "$archive"
elif ((explicit && !rollback)); then
  docker pull "$image"
fi
image_id="$(docker image inspect "$image" --format '{{.Id}}')"
[[ "$image_id" =~ ^sha256:[a-f0-9]+$ ]] || die '无法获取镜像 ID'
ids="$("${compose[@]}" ps -a -q "$service")"
[[ "$ids" != *$'\n'* ]] || die '仅支持单实例服务'
previous=
[[ -z "$ids" ]] || previous="$(docker inspect "$ids" --format '{{.Image}}')"
save_record() {
  printf 'service=%s\nimage=%s\nimage_id=%s\nprevious=%s\ncontext=%s\nendpoint=%s\ntime=%s\nstatus=%s\n' \
    "$service" "$image" "$image_id" "$previous" "$context" "$endpoint" "$(date -u +%FT%TZ)" "$1" > "$record.tmp"
  mv "$record.tmp" "$record"
}
save_record pending
printf 'services:\n  %s:\n    image: %s\n' "$service" "$image_id" > "$work/override.yml"
if ! "${compose[@]}" -f "$work/override.yml" up -d --no-deps --no-build --pull never --force-recreate --wait --wait-timeout 300 "$service"; then
  save_record failed
  die '更新失败，原配置保留；检查容器日志，确认数据兼容后使用 --rollback'
fi
cmp -s .env "$work/original" || die '.env 被并发修改，未覆盖；容器已更新，请核对状态'
if ((explicit || rollback)); then
  # 不执行记录内容；保留其他配置，原子替换当前镜像变量。
  cp -p .env "$work/env"
  awk -v key="$key" -v value="$image" '
    $0 !~ "^[[:space:]]*(export[[:space:]]+)?" key "[[:space:]]*=" {print}
    END {print key "=" value}
  ' .env > "$work/env"
  mv "$work/env" .env
fi
save_record success
echo "更新完成：$service -> $image"

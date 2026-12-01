#!/usr/bin/env bash
# 离线测试：隔离目录和模拟 Docker，不拉取镜像、不接触实际容器。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
mkdir -p "$test_dir/scripts" "$test_dir/bin"
cp "$root/scripts/update-service.sh" "$test_dir/scripts/"
cp "$root/compose-business.inc" "$test_dir/"
cd "$test_dir"
printf 'services:\n  cms:\n    image: ${CMS_IMAGE:-demo:old}\n' > docker-compose.yml
cat > bin/docker <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$TEST_LOG"
case "$*" in
  'context show') echo default ;;
  'info '*) echo daemon ;;
  'image inspect '*) echo sha256:abc ;;
  'inspect '*) echo sha256:def ;;
  *'config --services') echo cms ;;
  *'config --images cms') echo demo:old ;;
  *'ps -a -q cms') echo container ;;
  *' up '*) [[ "$*" == *'--no-deps --no-build --pull never'* ]] || exit 9
    [[ "${FAIL_UP:-0}" == 0 ]] || exit 1 ;;
esac
EOF
chmod +x bin/docker
export PATH="$test_dir/bin:$PATH" TEST_LOG="$test_dir/calls"
printf 'CMS_IMAGE=demo:old\n' > .env
bash scripts/update-service.sh --service cms --image demo:new
grep -qx 'CMS_IMAGE=demo:new' .env
bash scripts/update-service.sh --service cms --rollback
grep -qx 'CMS_IMAGE=sha256:def' .env
printf 'CMS_IMAGE=demo:old\n' > .env
if FAIL_UP=1 bash scripts/update-service.sh --service cms --image demo:broken; then exit 1; fi
grep -qx 'CMS_IMAGE=demo:old' .env
bash scripts/update-service.sh --service cms --rollback
grep -qx 'CMS_IMAGE=sha256:def' .env
: > "$TEST_LOG"
touch archive.tar
bash scripts/update-service.sh --service cms --image demo:archive --archive archive.tar
grep -q '^load -i archive.tar$' "$TEST_LOG"
if grep -q '^pull ' "$TEST_LOG"; then exit 1; fi
if bash scripts/update-service.sh --service missing --image demo:bad; then exit 1; fi
[[ ! -d .deployments/update.lock ]]
echo 'PASS: update, rollback, failure recovery, archive, disabled service'

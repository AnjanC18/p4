#!/usr/bin/env bash
# Program 10: Kubernetes Dashboard and CLI for Cluster Monitoring
# Run: bash program10.sh
set -euo pipefail

step() { printf '\n========== %s ==========\n' "$1"; }
run()  { printf '\n$ %s\n' "$*"; "$@"; }
die()  { echo "ERROR: $1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

[ "$(id -u)" -ne 0 ] || die "Run as a normal user, without sudo."

# ---------- Create project directory ----------
step "Creating Program-10 directory"
mkdir -p Program-10

# ---------- Detect system ----------
OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
case "$(uname -m)" in
  x86_64|amd64)  ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) die "Unsupported CPU: $(uname -m)" ;;
esac
[ "$OS" = "linux" ] || [ "$OS" = "darwin" ] || die "Use Linux, WSL or macOS."

pkg_install() {
  if have apt-get; then
    sudo apt-get update && sudo apt-get install -y "$@"
  elif have dnf; then
    sudo dnf install -y "$@"
  elif have pacman; then
    sudo pacman -Sy --noconfirm "$@"
  else
    die "No supported package manager. Install manually: $*"
  fi
}

install_binary() {  # $1 = name, $2 = URL
  local tmp
  tmp="$(mktemp)"
  curl -fL "$2" -o "$tmp"
  sudo mkdir -p /usr/local/bin
  sudo install -m 0755 "$tmp" "/usr/local/bin/$1"
  rm -f "$tmp"
}

# ---------- Install dependencies ----------
step "Installing dependencies"

if [ "$OS" = "darwin" ]; then
  if ! docker info >/dev/null 2>&1; then
    if [ -d /Applications/Docker.app ]; then
      open -a Docker
      echo "Waiting for Docker Desktop..."
      for _ in $(seq 1 60); do docker info >/dev/null 2>&1 && break; sleep 3; done
    else
      have brew || die "Install Homebrew from https://brew.sh and run again."
      brew install colima docker
      colima start --cpu 2 --memory 6
    fi
  fi
else
  have curl || pkg_install curl ca-certificates
  if ! have docker; then
    if have apt-get; then pkg_install docker.io
    elif have dnf;   then pkg_install moby-engine
    else                  pkg_install docker
    fi
  fi
  if ! docker info >/dev/null 2>&1; then
    if ! sudo docker info >/dev/null 2>&1; then
      sudo systemctl enable --now docker 2>/dev/null || sudo service docker start
      sleep 5
    fi
    if ! docker info >/dev/null 2>&1; then
      if id -nG | grep -qw docker; then
        die "Docker is not running. Start it and run again."
      fi
      echo "Adding $USER to the docker group..."
      sudo usermod -aG docker "$USER"
      # Restart this script with the new group (no logout needed)
      exec sg docker -c "bash $(printf '%q' "$0")"
    fi
  fi
fi
docker info >/dev/null 2>&1 || die "Docker is not running."

if ! have kubectl; then
  echo "Installing kubectl..."
  VER="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  install_binary kubectl "https://dl.k8s.io/release/${VER}/bin/${OS}/${ARCH}/kubectl"
fi

if ! have minikube; then
  echo "Installing minikube..."
  install_binary minikube "https://storage.googleapis.com/minikube/releases/latest/minikube-${OS}-${ARCH}"
fi

cd Program-10

# Stop the background dashboard and service processes when the script ends
PIDS=()
cleanup_bg() { for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; }
trap cleanup_bg EXIT

# Run a command in the background and wait until it prints a URL
start_bg() {  # $1 = log file, rest = command
  local log="$1" pid
  shift
  printf '\n$ %s\n' "$*"
  "$@" > "$log" 2>&1 &
  pid=$!
  PIDS+=("$pid")
  for _ in $(seq 1 150); do
    grep -q 'http://' "$log" && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 2
  done
  sleep 2
  cat "$log"
  grep -q 'http://' "$log" || echo "WARNING: no URL yet. See $(pwd)/$log"
}

step "Step 1: Initiate Minikube with specific CPUs and memory"
run minikube start --cpus=2 --memory=4096
run kubectl config use-context minikube
run kubectl wait --for=condition=Ready node --all --timeout=180s

step "Step 2: Enable Kubernetes Dashboard"
echo "The first start can take a few minutes..."
start_bg dashboard.log minikube dashboard

step "Step 3: Create deployment.yaml"
cat > deployment.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: nginx-deployment
  labels:
    app: nginx
spec:
  replicas: 2
  selector:
    matchLabels:
      app: nginx
  template:
    metadata:
      labels:
        app: nginx
    spec:
      containers:
        - name: nginx
          image: nginx:latest
          ports:
            - containerPort: 80
EOF
run cat deployment.yaml

step "Step 4: Create service.yaml"
cat > service.yaml <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: nginx-service
spec:
  selector:
    app: nginx
  ports:
    - protocol: TCP
      port: 80
      targetPort: 80
  type: NodePort
EOF
run cat service.yaml

step "Step 5: Apply Resources"
run kubectl apply -f deployment.yaml
run kubectl apply -f service.yaml
echo "Waiting for pods to be ready..."
kubectl rollout status deployment/nginx-deployment --timeout=300s

step "Step 6: Monitor via CLI"
run kubectl get pods

step "Step 7: Check Nodes"
run kubectl get nodes

step "Step 8: Check Services"
run kubectl get svc

# Pick the first nginx pod in place of <pod-name>
POD="$(kubectl get pods -l app=nginx -o jsonpath='{.items[0].metadata.name}')"

step "Step 9: Check Pod Logs"
run kubectl logs "$POD"
read -rp "Take your screenshots, then press Enter to continue..."

step "Step 10: Describe Pods"
run kubectl describe pod "$POD"
read -rp "Take your screenshots, then press Enter to continue..."

step "Step 11: Access the Application via Minikube"
start_bg service.log minikube service nginx-service

step "Step 12: Monitor all pods in the Minikube Dashboard"
grep -o 'http://[^ ]*' dashboard.log || echo "Run 'minikube dashboard' in another terminal."
echo "Open the link above if the browser did not open by itself."
read -rp "Take screenshots of nginx and the Dashboard, then press Enter to clean up..."

step "Step 12: Clean-up process"
run kubectl delete pods --all

step "Step 13: Delete All Services"
run kubectl delete svc --all

step "Step 14: Delete All Deployments"
run kubectl delete deployments --all

step "Program 10 completed"

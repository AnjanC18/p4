#!/usr/bin/env bash
# Program 9: Organize Kubernetes Pods using Labels and Namespaces
# Run: bash program9.sh
set -euo pipefail

step() { printf '\n========== %s ==========\n' "$1"; }
run()  { printf '\n$ %s\n' "$*"; "$@"; }
die()  { echo "ERROR: $1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

[ "$(id -u)" -ne 0 ] || die "Run as a normal user, without sudo."

# ---------- Create project directory ----------
step "Creating Program-9 directory"
mkdir -p Program-9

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
      colima start --cpu 2 --memory 4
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

step "Starting Kubernetes cluster"
minikube status >/dev/null 2>&1 || minikube start --driver=docker
run kubectl config use-context minikube
run kubectl wait --for=condition=Ready node --all --timeout=180s

cd Program-9

# ---------- Step 1 ----------
step "Step 1: Create namespaces.yaml"
cat > namespaces.yaml <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  name: dev
---
apiVersion: v1
kind: Namespace
metadata:
  name: prod
EOF
run cat namespaces.yaml

# ---------- Step 2, 3, 4 ----------
step "Step 2: Create pods.yaml"
cat > pods.yaml <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: frontend-pod
  namespace: dev
  labels:
    app: frontend
    env: dev
spec:
  containers:
    - name: frontend
      image: nginx
      ports:
        - containerPort: 80
---
apiVersion: v1
kind: Pod
metadata:
  name: backend-pod
  namespace: dev
  labels:
    app: backend
    env: dev
spec:
  containers:
    - name: backend
      image: nginx
      ports:
        - containerPort: 80
---
apiVersion: v1
kind: Pod
metadata:
  name: frontend-pod
  namespace: prod
  labels:
    app: frontend
    env: prod
spec:
  containers:
    - name: frontend
      image: nginx
      ports:
        - containerPort: 80
---
apiVersion: v1
kind: Pod
metadata:
  name: backend-pod
  namespace: prod
  labels:
    app: backend
    env: prod
spec:
  containers:
    - name: backend
      image: nginx
      ports:
        - containerPort: 80
EOF
run cat pods.yaml

step "Step 5: Apply the Namespaces & Pod YAML file"
run kubectl apply -f namespaces.yaml
# A new namespace needs a few seconds before it accepts pods
for ns in dev prod; do
  for _ in $(seq 1 30); do
    kubectl get serviceaccount default -n "$ns" >/dev/null 2>&1 && break
    sleep 2
  done
done
run kubectl apply -f pods.yaml

echo "Waiting for pods to be ready (first image download takes a while)..."
kubectl wait --for=condition=Ready pod --all -n dev  --timeout=300s
kubectl wait --for=condition=Ready pod --all -n prod --timeout=300s

step "Step 6: Verify Pods by Namespace"
run kubectl get pods -n dev
run kubectl get pods -n prod

step "Step 7: Check pod status"
run kubectl get pods

step "Step 8: Filter Pods by Label"
run kubectl get pods -n dev -l app=frontend
run kubectl get pods -n prod -l app=backend

# Pause so the output above can be captured before clean-up
read -rp "Take your screenshots, then press Enter to clean up..."

step "Step 9: Clean-up process"
run kubectl delete pods --all

step "Step 10: Delete All Services"
run kubectl delete svc --all

step "Step 11: Delete All Deployments"
run kubectl delete deployments --all

step "Program 9 completed"

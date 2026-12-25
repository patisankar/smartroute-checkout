# Deploy to AKS or EKS

This project uses two plain Kubernetes YAML files: one creates the namespace, and one defines the workload. It assumes the cluster already has an ingress controller and that PostgreSQL and Redis are reachable as managed services.

## 1. Build and push the images

From the repository root, choose a registry and tag, then build and push:

```sh
REGISTRY=your-registry.example/team
TAG=dev
docker build -t "$REGISTRY/smart-checkout-api:$TAG" ./backend
docker build -t "$REGISTRY/smart-checkout-java:$TAG" ./java-backend
docker build -t "$REGISTRY/smart-checkout-frontend:$TAG" ./frontend
docker build -t "$REGISTRY/smart-checkout-ml:$TAG" ./ml
docker push "$REGISTRY/smart-checkout-api:$TAG"
docker push "$REGISTRY/smart-checkout-java:$TAG"
docker push "$REGISTRY/smart-checkout-frontend:$TAG"
docker push "$REGISTRY/smart-checkout-ml:$TAG"
```

## 2. Set cluster values

Edit `smart-checkout.yaml` and replace:

- `replace-with-registry` and the `dev` tag in the four image names.
- `replace-with-managed-postgres-host` with the database endpoint.
- `checkout.example.com` with the hostname routed to the cluster ingress.

Apply the namespace first, then create the `smart-checkout-secrets` Kubernetes Secret in it with `DB_PASSWORD`, `SECRET_KEY_BASE`, `REDIS_URL`, `JAVA_SERVICE_TOKEN`, `MCP_SERVICE_TOKEN`, `OAUTH_CLIENT_SECRET`, and `ML_SERVICE_TOKEN` keys. Point the `OIDC_*` and `OAUTH_*` values in the ConfigMap at your identity provider; the realm must issue access tokens with audience `smartroute-api`, a `realm_access.roles` claim (`ops`, `merchant`), and a `merchant_id` claim for merchant users. Prefer your cloud secret integration. Keep credentials out of this file and source control.

## 3. Apply and inspect

```sh
kubectl apply -f k8s/namespace.yaml
# Create smart-checkout-secrets through your cloud secret integration here.
kubectl apply -f k8s/smart-checkout.yaml
kubectl -n smart-checkout get pods,services,ingress
kubectl -n smart-checkout logs deploy/smart-checkout-api
```

Use your AKS or EKS cluster context. The manifest uses an `nginx` ingress class and expects a TLS secret named `smart-checkout-tls`; change those for your cluster. Set up DNS and TLS for the hostname before exposing a real environment.

The MCP endpoint is intentionally **not** exposed through the ingress. Reach it with `kubectl port-forward svc/smart-checkout-java 8081` or an internal-only route; it requires the `X-Mcp-Service-Token` header. Keep the token with your MCP client and in the Kubernetes Secret; do not expose it in a browser bundle.

The `/api` ingress path covers REST and GraphQL. Keycloak is not deployed by these manifests; use an external OIDC provider (the local Compose realm in `keycloak/` shows the required clients, roles, and claims).

The ML service is one replica because the generated dataset, model, and observed outcomes are stored on its persistent volume. The API starts with one replica to keep the demo's database preparation simple. Before scaling this project, move migrations to a one-off deployment step and move ML files to coordinated shared storage.

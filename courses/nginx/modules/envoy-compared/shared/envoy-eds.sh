# The xDS lesson's Envoy: ~/lab/envoy/envoy.yaml with a listener on 8580 sending everything to the cluster
# apps, whose endpoints come from the file ~/lab/envoy/eds/apps.yaml (EDS from the file system, watched
# for files moved into ~/lab/envoy/eds), listing app1 and app2; started through ~/lab/envoy/apply
@include envoy-apply.sh
mkdir -p /home/learner/lab/envoy/eds
cat > /home/learner/lab/envoy/envoy.yaml <<'EOF'
node:
  id: lab-envoy
  cluster: lab
admin:
  address:
    socket_address: { address: 127.0.0.1, port_value: 8588 }
static_resources:
  listeners:
  - name: web
    address:
      socket_address: { address: 0.0.0.0, port_value: 8580 }
    filter_chains:
    - filters:
      - name: envoy.filters.network.http_connection_manager
        typed_config:
          "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
          stat_prefix: web
          route_config:
            name: local
            virtual_hosts:
            - name: all
              domains: ["*"]
              routes:
              - match: { prefix: "/" }
                route: { cluster: apps }
          http_filters:
          - name: envoy.filters.http.router
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
  clusters:
  - name: apps
    type: EDS
    connect_timeout: 1s
    eds_cluster_config:
      eds_config:
        path_config_source:
          path: /home/learner/lab/envoy/eds/apps.yaml
          watched_directory:
            path: /home/learner/lab/envoy/eds
EOF
cat > /home/learner/lab/envoy/eds/apps.yaml <<'EOF'
resources:
- "@type": type.googleapis.com/envoy.config.endpoint.v3.ClusterLoadAssignment
  cluster_name: apps
  endpoints:
  - lb_endpoints:
    - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
    - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
EOF
/home/learner/lab/envoy/apply > /dev/null

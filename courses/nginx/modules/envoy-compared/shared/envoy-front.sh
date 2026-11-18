# The resilience lesson's front half, ~/lab/envoy/front.yaml: the admin interface on 127.0.0.1:8588 and a
# listener on 8580 that sends every request to the cluster apps. The clusters go in ~/lab/envoy/clusters.yaml,
# and cat joins the two into ~/lab/envoy/envoy.yaml. Writes the apply helper too; starts nothing.
@include envoy-apply.sh
cat > /home/learner/lab/envoy/front.yaml <<'EOF'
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
EOF

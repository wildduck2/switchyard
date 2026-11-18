# An Envoy that balances every request on 8580 over app1, app2 and app3 by round robin, with the
# admin interface on 127.0.0.1:8588: ~/lab/envoy/envoy.yaml, started through ~/lab/envoy/apply
@include envoy-apply.sh
cat > /home/learner/lab/envoy/envoy.yaml <<'EOF'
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
    type: STATIC
    connect_timeout: 1s
    lb_policy: ROUND_ROBIN
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
EOF
/home/learner/lab/envoy/apply > /dev/null

# Envoy's side of "The same proxy on both": ~/lab/envoy/proxy.yaml, api.example.test on 8580, /healthz
# answered by Envoy, everything else to app1 and app2 with active health checks, outlier detection, a
# retry on another host, a 2 s timeout and an x-proxy header; started through ~/lab/envoy/apply
@include envoy-apply.sh
cat > /home/learner/lab/envoy/proxy.yaml <<'EOF'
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
            ignore_port_in_host_matching: true
            virtual_hosts:
            - name: api
              domains: ["api.example.test"]
              response_headers_to_add:
              - header: { key: x-proxy, value: envoy }
              routes:
              - match: { path: "/healthz" }
                direct_response:
                  status: 200
                  body: { inline_string: "ok\n" }
              - match: { prefix: "/" }
                route:
                  cluster: apps
                  timeout: 2s
                  retry_policy:
                    retry_on: connect-failure,reset,gateway-error
                    num_retries: 1
                    retry_host_predicate:
                    - name: envoy.retry_host_predicates.previous_hosts
                      typed_config:
                        "@type": type.googleapis.com/envoy.extensions.retry.host.previous_hosts.v3.PreviousHostsPredicate
                    host_selection_retry_max_attempts: 3
          http_filters:
          - name: envoy.filters.http.router
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
    health_checks:
    - timeout: 1s
      interval: 2s
      no_traffic_interval: 2s
      unhealthy_threshold: 2
      healthy_threshold: 2
      http_health_check: { path: "/health" }
    outlier_detection:
      consecutive_5xx: 3
      base_ejection_time: 30s
      max_ejection_percent: 50
EOF
/home/learner/lab/envoy/apply /home/learner/lab/envoy/proxy.yaml > /dev/null

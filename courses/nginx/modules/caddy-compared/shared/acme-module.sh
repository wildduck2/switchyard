# nginx's ACME module, loaded once: its load_module line at the top of nginx.conf
grep -q 'ngx_http_acme_module' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf

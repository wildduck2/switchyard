# njs for http, loaded once at the top of nginx.conf; QuickJS for every http script, and the folder
# the scripts live in. Safe to run twice: the grep keeps a second load_module line out
grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf
sudo mkdir -p /etc/nginx/njs
printf 'js_engine qjs;\njs_path /etc/nginx/njs/;\n' | sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null

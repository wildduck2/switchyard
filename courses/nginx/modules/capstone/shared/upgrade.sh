# Upgrade the running nginx to the debug build under load: 20 s of hey against the site, and the
# USR2, WINCH and QUIT steps while it runs. The report goes to /home/learner/lab/load.txt
grep -q 'ngx_http_acme_module-debug.so' /etc/nginx/nginx.conf || sudo sed -i 's|modules/ngx_http_acme_module.so|modules/ngx_http_acme_module-debug.so|' /etc/nginx/nginx.conf
sudo cp /usr/sbin/nginx-debug /usr/sbin/nginx.new && sudo mv -f /usr/sbin/nginx.new /usr/sbin/nginx
sudo nginx -t -q
hey -z 20s -c 4 -q 25 https://www.example.test/ > /home/learner/lab/load.txt 2>&1 &
i=0; until [ "$(ss -Htn state established '( sport = :443 )' | wc -l)" -ge 4 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
old=$(cat /run/nginx.pid)
sudo kill -USR2 "$old"
i=0; until [ -e /run/nginx.pid.oldbin ] && [ -s /run/nginx.pid ] && [ "$(cat /run/nginx.pid)" != "$old" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
i=0; until [ "$(pgrep -c -P "$(cat /run/nginx.pid)")" -ge 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
sudo kill -WINCH "$old"
i=0; while ps --ppid "$old" -o args= | grep -qx 'nginx: worker process' && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
sudo kill -QUIT "$old"
i=0; while [ -e /run/nginx.pid.oldbin ] && [ $i -lt 80 ]; do i=$((i+1)); sleep 0.25; done
wait

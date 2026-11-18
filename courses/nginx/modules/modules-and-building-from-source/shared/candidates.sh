# ~/lab/candidates: good.so (the image filter as packaged), old.so (the image filter with its version number
# changed to 1031007), other.so (the XSLT module with one signature digit flipped); safe to run twice
mkdir -p /home/learner/lab/candidates
cp /usr/lib/nginx/modules/ngx_http_image_filter_module.so /home/learner/lab/candidates/good.so
cp /usr/lib/nginx/modules/ngx_http_image_filter_module.so /home/learner/lab/candidates/old.so
cp /usr/lib/nginx/modules/ngx_http_xslt_filter_module.so /home/learner/lab/candidates/other.so
rm -f /home/learner/lab/candidates/gone.so
python3 -I - /home/learner/lab/candidates/old.so /home/learner/lab/candidates/other.so > /dev/null <<'EOF'
import re, struct, sys

old, other = sys.argv[1], sys.argv[2]

data = bytearray(open(old, 'rb').read())
for m in re.finditer(rb'\xff{16}\x00{24}' + struct.pack('<Q', 1031008), data):
    data[m.start() + 40:m.start() + 48] = struct.pack('<Q', 1031007)
open(old, 'wb').write(data)

data = bytearray(open(other, 'rb').read())
for m in re.finditer(rb'[0-9],[0-9],[0-9],[01]{30,}\x00', data):
    digit = m.start() + 6
    data[digit] = ord('1') if data[digit] == ord('0') else ord('0')
open(other, 'wb').write(data)
EOF

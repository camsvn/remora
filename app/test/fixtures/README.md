# Test certificates (test-only, not secret)

`tv_*` mimic the certificate the household Samsung Q60 presents on port 8002:
leaf `CN=SmartViewSDK`, issued by `CN=SmartViewSDK Root Ceritificate Authority` (Samsung's spelling), SAN `IP:127.0.0.1`.
`other_leaf.*` is an unrelated self-signed certificate, used to test that a pinned fingerprint rejects a different TV.

Regenerate from Git Bash in this folder:

```bash
export MSYS_NO_PATHCONV=1
printf 'subjectAltName=IP:127.0.0.1\nbasicConstraints=CA:FALSE\n' > leaf_ext.cnf
openssl req -x509 -newkey rsa:2048 -nodes -keyout tv_ca.key -out tv_ca.pem -days 36500 \
  -subj "/C=KR/O=SmartViewSDK/CN=SmartViewSDK Root Ceritificate Authority" -addext "basicConstraints=critical,CA:TRUE"
openssl req -newkey rsa:2048 -nodes -keyout tv_leaf.key -out tv_leaf.csr -subj "/C=KR/O=SmartViewSDK/CN=SmartViewSDK"
openssl x509 -req -in tv_leaf.csr -CA tv_ca.pem -CAkey tv_ca.key -CAcreateserial -out tv_leaf.pem -days 36500 -extfile leaf_ext.cnf
cat tv_leaf.pem tv_ca.pem > tv_chain.pem
openssl req -x509 -newkey rsa:2048 -nodes -keyout other_leaf.key -out other_leaf.pem -days 36500 \
  -subj "/CN=Other Device" -addext "subjectAltName=IP:127.0.0.1"
rm -f tv_leaf.csr tv_ca.srl tv_ca.key leaf_ext.cnf
```

"""比较两个 APKS 里注入的 JS（lib/arm64-v8a/liblab.startup.so）是否一致。"""
import hashlib, io, sys, zipfile

def payload(path):
    outer = zipfile.ZipFile(path)
    arm = zipfile.ZipFile(io.BytesIO(outer.read("arm.apk")))
    for info in arm.infolist():
        if info.filename.endswith("liblab.startup.so"):
            data = arm.read(info.filename)
            return len(data), hashlib.sha256(data).hexdigest()
    raise SystemExit("payload not found in " + path)

a = payload(sys.argv[1])
b = payload(sys.argv[2])
print("A", a)
print("B", b)
print("IDENTICAL" if a == b else "DIFFERENT")

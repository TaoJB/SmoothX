# SmoothX (bản nguồn, CHƯA biên dịch / chưa test trên máy)
Rootless:  make clean package FINALPACKAGE=1
RootHide:  make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide  (cần Theos bản roothide)
Sau khi cài: respring. Bật/tắt nhiệt xong nên chờ vài giây; kiểm tra log thermalmonitord.
Gỡ lỗi: nếu lỗi, vào safe mode và gỡ tweak. Khởi động lại máy sẽ xoá trạng thái tắt nhiệt đến khi SpringBoard nạp lại.

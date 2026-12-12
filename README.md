# eSIM Lingling – SIM Du Lịch Quốc Tế

Website tĩnh trưng bày và đặt mua eSIM du lịch quốc tế cho thương hiệu **eSIM Lingling** tại địa chỉ miễn phí: **https://esimlingling.github.io** (chi phí vận hành 0đ trên GitHub Pages).

- **Slogan:** Hạ cánh là có mạng – Quét mã là vi vu.
- **Zalo tư vấn & đặt hàng:** `0866.913.918` (8:00 – 22:00 hằng ngày)
- **Điểm đến đang hiển thị (giai đoạn thí điểm):** Nhật Bản, Hàn Quốc, Thái Lan, Trung Quốc, Singapore, Malaysia, Đài Loan, Mỹ. *(Châu Âu và Đông Nam Á đang tạm ẩn trong `config.json` để chờ bổ sung danh sách nước cụ thể; có thể bật lại bất kỳ lúc nào.)*

> **Lưu ý bảo mật quan trọng:** Kho mã nguồn GitHub Pages này là **công khai**. Tuyệt đối KHÔNG tải file Excel nguồn, file giá mua hay thông tin tài khoản ngân hàng lên đây. Thư mục `private/` và mọi file `.xlsx`, `.docx` đã được chặn tự động trong `.gitignore`.

---

## 1. Xem thử website ngay trên máy tính Windows 10/11 (Edge)

Bạn không cần cài thêm phần mềm gì để xem thử:

1. Mở thư mục `esimlingling.github.io` bằng File Explorer.
2. Nhấp đúp vào file `index.html` → chọn mở bằng **Microsoft Edge**.
3. Thử 6 thao tác kiểm tra nhanh:
   - Nhấn `F12` trên bàn phím → bấm biểu tượng điện thoại (Toggle device emulation) → chọn chiều rộng **360px** và kiểm tra trang không bị tràn ngang.
   - Gõ `nhat` hoặc `japan` vào ô **Bạn đi đâu?**, chọn `5 ngày` → kiểm tra 3 thẻ gói gợi ý hiện ngay lập tức phía dưới mà không cần bấm thêm nút.
   - Mở trang **eSIM Nhật Bản**, kiểm tra cột cuối **Số ngày khác (1–30)** được tô màu đồng bộ với ô chọn ngày.
   - Đổi số ngày thành `31` để thấy thông báo nhắn Zalo báo giá chuyến đi dài.
   - Tích chọn **Nhận SIM vật lý** ở một gói rồi bấm **Đặt qua Zalo** → kiểm tra khung đặt hiện thêm 2 ô bắt buộc **SĐT** + **Địa chỉ**, có ô chọn **Số lượng SIM**, còn Họ tên & Email không bắt buộc.
   - Mở trang **Hướng dẫn** để xem đủ 3 bước cho iPhone và Android, và mở **Kiểm tra eSIM** để kiểm tra cú pháp `*#06#`.

---

## 2. Đưa website lên GitHub Pages (từng bước cho Windows)

### Cách A: Dùng trình duyệt Microsoft Edge (nhanh nhất, không cần cài gì)

1. Mở **Microsoft Edge**, đăng nhập tài khoản GitHub tên **`esimlingling`** tại https://github.com.
2. Bấm dấu **`+`** ở góc phải trên → chọn **New repository**.
3. Ở ô **Repository name**, nhập chính xác: `esimlingling.github.io`.
4. Chọn **Public** → bấm **Create repository**.
5. Ở trang kho mới tạo, bấm dòng **uploading an existing file**.
6. Mở thư mục `E:\2026 eSim\esimlingling.github.io`, chọn **TẤT CẢ** các thư mục và file bên trong (**TRỪ** thư mục `private` và thư mục ẩn `.git`), kéo thả vào trình duyệt Edge.
7. Chờ tải xong, kéo xuống dưới bấm nút xanh **Commit changes**.
8. Vào mục **Settings** (trên cùng của kho) → bên trái chọn **Pages**.
9. Ở mục **Branch**, chọn **`main`** và thư mục **`/ (root)`** → bấm **Save**.
10. Chờ khoảng 1–2 phút, mở địa chỉ **https://esimlingling.github.io** trên Edge và điện thoại để kiểm tra.

### Cách B: Dùng GitHub Desktop (khuyên dùng khi cập nhật giá định kỳ)

1. Tải và cài **GitHub Desktop** tại https://desktop.github.com rồi đăng nhập tài khoản `esimlingling`.
2. Chọn **File → Add local repository...** → trỏ tới thư mục `E:\2026 eSim\esimlingling.github.io`.
3. Bấm **Publish repository** (nhớ bỏ tích *Keep this code private* để chọn Public vì GitHub Pages miễn phí cần kho công khai).
4. Những lần sau khi cập nhật giá xong, chỉ cần mở GitHub Desktop → gõ mô tả ngắn (ví dụ: `Cap nhat gia ngay 15/12/2026`) → bấm **Commit to main** → bấm **Push origin**.

### Cách C: Đẩy lên GitHub nhanh bằng Windows PowerShell (1 lệnh duy nhất)

1. Nhấn phím **Windows**, gõ `PowerShell` → mở **Windows PowerShell**.
2. Chuyển vào thư mục website:
   ```powershell
   cd "E:\2026 eSim\esimlingling.github.io"
   ```
3. **Lần đầu tiên đẩy từ PowerShell** (nếu trước đó đã tải file thủ công lên GitHub web, cần `-FirstPush` để đồng bộ sạch lịch sử):
   - Nếu bạn đã đổi tên tài khoản thành `esimlingling`:
     ```powershell
     powershell -ExecutionPolicy Bypass -File .\tools\push_github.ps1 -RepoUrl "https://github.com/esimlingling/esimlingling.github.io.git" -FirstPush
     ```
   - *(Nếu vẫn đang dùng tên tài khoản `esimlingling-lab`, thay `esimlingling/esimlingling.github.io.git` bằng `esimlingling-lab/esimlingling.github.io.git`.)*
4. Khi cửa sổ **Sign in to GitHub** bật lên, bấm **Sign in with your browser** → xác nhận đăng nhập tài khoản GitHub trên Edge → PowerShell sẽ tự đẩy toàn bộ file lên.
5. **Từ lần thứ 2 trở đi**, mỗi khi cập nhật giá hay sửa giao diện xong chỉ cần chạy đúng 1 lệnh:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\push_github.ps1 -Message "Cap nhat giao dien dien thoai"
   ```
   Script sẽ tự động chạy `build.ps1` → `verify.ps1` (chặn đẩy nếu có lỗi hoặc lọt file nhạy cảm) → commit → đẩy lên GitHub Pages.

---

## 3. Cách bật/tắt điểm đến (ví dụ Châu Âu, Đông Nam Á) và cập nhật ngày giá

1. Mở file `config.json` bằng **Notepad**.
2. Để hiện lại Châu Âu và Đông Nam Á khi đã có danh sách nước cụ thể, sửa dòng:
   ```json
   "hidden_destinations": []
   ```
3. Để đổi ngày hiển thị *"Cập nhật giá ngày..."*, sửa giá trị `price_updated_display` trong `config.json`.
4. Lưu file, mở **Windows PowerShell** tại thư mục dự án và chạy 2 lệnh sau để tạo lại toàn bộ HTML và kiểm tra an toàn tự động:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\build.ps1
   powershell -ExecutionPolicy Bypass -File .\tools\verify.ps1
   ```
5. Nếu thấy dòng `SUMMARY: ... PASSED, 0 FAILED`, đẩy lại lên GitHub bằng GitHub Desktop.

---

## 4. Đăng ký Google Search Console sau khi website lên mạng

1. Mở https://search.google.com/search-console trên Edge và đăng nhập bằng Gmail của shop.
2. Chọn khung **URL prefix**, nhập `https://esimlingling.github.io/` rồi bấm **Continue**.
3. Chọn cách xác minh **HTML tag**, sao chép thẻ `<meta name="google-site-verification" ...>` và nhờ cập nhật vào `tools/build.ps1`, chạy lại `build.ps1`, đẩy lên GitHub rồi bấm **Verify**.
4. Sau khi xác minh xong, vào mục **Sitemaps** ở menu trái, gõ `sitemap.xml` rồi bấm **Submit**.

---

## 5. Cấu trúc thư mục

- `index.html`, `esim-*/index.html`, `huong-dan-cai-dat-esim/`, `kiem-tra-esim/`, `chinh-sach/`, `hoi-dap/`, `doi-tac/`, `404.html`: các trang HTML tĩnh đã dựng sẵn đầy đủ giá bán lẻ và dữ liệu SEO/AI.
- `sitemap.xml`, `robots.txt`, `llms.txt`: tệp hỗ trợ Google và trợ lý AI đọc hiểu sản phẩm.
- `src/css/style.css`, `src/js/app.js`, `src/content/destinations_content.json`: giao diện, logic gợi ý/đặt hàng Zalo và nội dung tiếng Việt.
- `assets/img/`: logo, favicon, ảnh chia sẻ mạng xã hội, cờ SVG quốc gia, hình minh họa hướng dẫn cài đặt.
- `data/`: dữ liệu JSON chỉ chứa giá bán lẻ công khai.
- `tools/`: công cụ dựng trang (`build.ps1`, `build.py`), kiểm tra tự động (`verify.ps1`, `check_no_cost.py`) và xử lý bảng giá nguồn (`import_supplier.py`, `export_json.py`).
- `private/`: thư mục cục bộ (đã loại khỏi Git) để chứa file Excel nội bộ khi cập nhật giá.

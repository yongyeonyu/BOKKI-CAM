"""STORETXT1115: adds the Light Effect, Multi Photo and Depth Monitor sections and a new promotional text to the
eight App Store locales other than en-US and ko. Run once on 2026-11-15; it refuses to add the sections twice.

  set -a; . Scripts/testflight.env; set +a
  python3 Scripts/store/update_listing_text_l10n8.py <state.json from a listing read> [--apply]
"""
import sys, json
sys.path.insert(0, "Scripts/testflight")
import asc
state = json.load(open(sys.argv[1])); apply = len(sys.argv) > 2 and sys.argv[2] == "--apply"
T = {
 "ja": dict(marker="写真と動画を撮影し、",
  promo="水平ロック、マルチカメラ、プロンプター、構図ガイド、HUD、LUT、光の効果 Glow と Starlight。BOKKI CAMで次のストーリーを撮影しましょう。",
  add="""ライトエフェクト
Glowは街灯や看板、テールランプに光の尾を、Starlightは星形の光条を加えます。角度、長さ、強さを調整できます。写真と30fpsまでの標準ビデオで利用でき、対応状況は端末とモードによって異なります。

MULTI PHOTO
iPhoneの背面レンズで同時に撮影し、レンズごとに1枚の写真として保存します。Mergeは広角と超広角の写真を1枚の大きな写真にまとめます。利用できるレンズは端末によって異なります。

深度モニター
LiDARまたはTrueDepthを搭載した端末では、カメラのプレビューに深度情報を表示できます。搭載していない端末では表示されません。"""),
 "zh-Hans": dict(marker="拍摄照片和视频，",
  promo="水平锁定、多摄像头、提词器、构图参考线、HUD、LUT 色彩，以及 Glow 和 Starlight 光效。用 BOKKI CAM 记录你的下一个故事。",
  add="""光效
Glow 为路灯、招牌和车尾灯添加光迹，Starlight 添加星芒。可调整角度、长度和强度。适用于照片和最高 30 fps 的标准视频，可用情况因设备和模式而异。

MULTI PHOTO
使用 iPhone 的后置镜头同时拍摄，并将每个镜头保存为单独的照片。Merge 可将广角和超广角照片合成为一张更大的照片。可用镜头因设备而异。

深度监看
在配备 LiDAR 或 TrueDepth 的设备上，可在相机预览中查看深度信息。没有该硬件的设备不会显示。"""),
 "zh-Hant": dict(marker="拍攝照片和影片，",
  promo="水平鎖定、多鏡頭、提詞器、構圖參考線、HUD、LUT 色彩，以及 Glow 和 Starlight 光效。用 BOKKI CAM 記錄你的下一個故事。",
  add="""光效
Glow 為路燈、招牌和車尾燈加上光跡，Starlight 加上星芒。可調整角度、長度和強度。適用於照片和最高 30 fps 的標準影片，可用情況因裝置和模式而異。

MULTI PHOTO
使用 iPhone 的後置鏡頭同時拍攝，並將每個鏡頭儲存為單獨的照片。Merge 可將廣角和超廣角照片合成為一張更大的照片。可用鏡頭因裝置而異。

深度監看
在配備 LiDAR 或 TrueDepth 的裝置上，可在相機預覽中查看深度資訊。沒有該硬體的裝置不會顯示。"""),
 "vi": dict(marker="Chụp ảnh, quay video",
  promo="Khóa đường chân trời, đa camera, máy nhắc chữ, hướng dẫn bố cục, HUD, màu LUT và hiệu ứng ánh sáng Glow, Starlight. Ghi lại câu chuyện tiếp theo với BOKKI CAM.",
  add="""HIỆU ỨNG ÁNH SÁNG
Glow thêm vệt sáng cho đèn đường, biển hiệu và đèn hậu; Starlight thêm tia sáng hình sao. Chỉnh góc, độ dài và cường độ. Dùng được cho ảnh và video tiêu chuẩn đến 30 fps; khả dụng tùy thiết bị và chế độ.

MULTI PHOTO
Chụp cùng lúc bằng các ống kính sau của iPhone và lưu mỗi ống kính thành một ảnh riêng. Merge ghép ảnh góc rộng và siêu rộng thành một ảnh lớn hơn. Ống kính khả dụng tùy thiết bị.

MÀN HÌNH ĐỘ SÂU
Trên thiết bị có LiDAR hoặc TrueDepth, xem thông tin độ sâu trong bản xem trước camera. Không hiển thị trên thiết bị không có phần cứng này."""),
 "th": dict(marker="ถ่ายภาพและวิดีโอ",
  promo="ล็อกแนวระดับ กล้องหลายตัว เทเลพรอมป์เตอร์ เส้นช่วยจัดองค์ประกอบ HUD สี LUT และเอฟเฟกต์แสง Glow กับ Starlight บันทึกเรื่องราวใหม่ด้วย BOKKI CAM",
  add="""เอฟเฟกต์แสง
Glow เพิ่มเส้นแสงให้โคมไฟ ป้ายไฟ และไฟท้ายรถ ส่วน Starlight เพิ่มแฉกแสงรูปดาว ปรับมุม ความยาว และความเข้มได้ ใช้ได้กับภาพถ่ายและวิดีโอมาตรฐานสูงสุด 30 fps การรองรับขึ้นอยู่กับอุปกรณ์และโหมด

MULTI PHOTO
ถ่ายด้วยเลนส์หลังของ iPhone พร้อมกัน และเก็บภาพจากแต่ละเลนส์แยกกัน Merge รวมภาพมุมกว้างและมุมกว้างพิเศษเป็นภาพเดียวที่ใหญ่ขึ้น เลนส์ที่ใช้ได้ขึ้นอยู่กับอุปกรณ์

มอนิเตอร์ความลึก
บนอุปกรณ์ที่มี LiDAR หรือ TrueDepth ดูข้อมูลความลึกในภาพพรีวิวของกล้องได้ อุปกรณ์ที่ไม่มีฮาร์ดแวร์นี้จะไม่แสดง"""),
 "id": dict(marker="Ambil foto dan video, lalu",
  promo="Kunci horizon, multikamera, teleprompter, panduan komposisi, HUD, warna LUT, serta efek cahaya Glow dan Starlight. Rekam cerita berikutnya dengan BOKKI CAM.",
  add="""EFEK CAHAYA
Glow menambahkan jejak cahaya pada lampu, papan nama, dan lampu belakang kendaraan; Starlight menambahkan sinar berbentuk bintang. Atur sudut, panjang, dan intensitasnya. Tersedia untuk foto dan video standar hingga 30 fps; ketersediaan berbeda menurut perangkat dan mode.

MULTI PHOTO
Potret dengan lensa belakang iPhone pada saat yang sama dan simpan tiap lensa sebagai foto tersendiri. Merge menggabungkan foto lebar dan ultra lebar menjadi satu gambar yang lebih besar. Lensa yang tersedia berbeda menurut perangkat.

MONITOR KEDALAMAN
Pada perangkat dengan LiDAR atau TrueDepth, lihat informasi kedalaman di pratinjau kamera. Tidak ditampilkan pada perangkat tanpa perangkat keras tersebut."""),
 "ms": dict(marker="Ambil foto dan video, kemudian",
  promo="Kunci ufuk, multikamera, teleprompter, panduan komposisi, HUD, warna LUT, serta kesan cahaya Glow dan Starlight. Rakam kisah seterusnya dengan BOKKI CAM.",
  add="""KESAN CAHAYA
Glow menambah jejak cahaya pada lampu, papan tanda dan lampu belakang kenderaan; Starlight menambah sinar berbentuk bintang. Laraskan sudut, panjang dan keamatan. Tersedia untuk foto dan video standard sehingga 30 fps; ketersediaan berbeza mengikut peranti dan mod.

MULTI PHOTO
Ambil gambar dengan lensa belakang iPhone pada masa yang sama dan simpan setiap lensa sebagai foto tersendiri. Merge menggabungkan foto lebar dan ultra lebar menjadi satu gambar yang lebih besar. Lensa yang tersedia berbeza mengikut peranti.

MONITOR KEDALAMAN
Pada peranti dengan LiDAR atau TrueDepth, lihat maklumat kedalaman dalam pratonton kamera. Tidak dipaparkan pada peranti tanpa perkakasan tersebut."""),
 "hi": dict(marker="फ़ोटो और वीडियो लेकर",
  promo="हॉराइज़न लॉक, मल्टीकैम, टेलीप्रॉम्प्टर, फ़्रेमिंग गाइड, HUD, LUT रंग और Glow व Starlight लाइट इफ़ेक्ट। BOKKI CAM से अपनी अगली कहानी रिकॉर्ड करें।",
  add="""लाइट इफ़ेक्ट
Glow लैंप, साइनबोर्ड और टेल लाइट पर रोशनी की लकीरें जोड़ता है; Starlight तारे जैसी किरणें जोड़ता है। कोण, लंबाई और तीव्रता सेट करें। फ़ोटो और 30 fps तक के सामान्य वीडियो के लिए उपलब्ध; उपलब्धता डिवाइस और मोड पर निर्भर है।

MULTI PHOTO
iPhone के रियर लेंस से एक ही समय पर शूट करें और हर लेंस की फ़ोटो अलग सहेजें। Merge वाइड और अल्ट्रा वाइड फ़ोटो को जोड़कर एक बड़ी तस्वीर बनाता है। उपलब्ध लेंस डिवाइस पर निर्भर हैं।

डेप्थ मॉनिटर
LiDAR या TrueDepth वाले डिवाइस पर कैमरा प्रीव्यू में गहराई की जानकारी देखें। जिन डिवाइस में यह हार्डवेयर नहीं है, उनमें यह नहीं दिखता।"""),
}
ok = True
for v in state["versions"]:
    t = T.get(v["locale"])
    if not t: continue
    d = v["description"]; i = d.find("\n" + t["marker"])
    assert i > 0, v["locale"]
    assert t["add"].split("\n")[0] not in d, "already added " + v["locale"]
    new = d[:i].rstrip("\n") + "\n\n" + t["add"] + "\n" + d[i:]
    print(v["locale"], "desc", len(d), "->", len(new), "| promo", len(t["promo"]))
    assert len(new) <= 4000 and len(t["promo"]) <= 170, v["locale"]
    if apply:
        code, body = asc.api("PATCH", f"/v1/appStoreVersionLocalizations/{v['lid']}", {"data": {"type": "appStoreVersionLocalizations", "id": v["lid"], "attributes": {"description": new, "promotionalText": t["promo"]}}})
        print("  PATCH", code, "" if code == 200 else asc.describe_error(body)[:300]); ok &= code == 200
        code, body = asc.api("GET", f"/v1/appStoreVersionLocalizations/{v['lid']}")
        a = body["data"]["attributes"]; same = a["description"] == new and a["promotionalText"] == t["promo"]
        print("  readback", "match" if same else "MISMATCH"); ok &= same
print("ALL_OK" if ok else "FAILED")

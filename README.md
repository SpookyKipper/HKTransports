<p align="center">
  <img src="assets/images/logo.png" width="104" alt="HKTransports icon">
</p>

<h1 align="center">HKTransports</h1>

<p align="center">
  資訊最詳盡的香港交通工具App，一App看盡全港交通工具預計到站時間、時間表、路線、站點、地圖、通告及轉乘資訊。
</p>

<center>

For English version, see [README.en.md](README.en.md)
</center>

# 功能

- 🌟️ 流暢漂亮UI界面：基於最新 Material 3 Expressive 設計語言以及使用動態顏色+光暗雙模式
- 🌟️ 最詳盡資訊：可接駁各營運商專有API，提供開放數據以外的資訊
- ✅ 置頂路線車站至螢幕最上方，一次看多條路線ETA
- ✅ 收藏路線至各個群組，方便看常用路線
- ✅ 中英雙語言
- ✅ 向量地圖（Vector Map）提供高清地圖顯示
- ✅ 可啓用定位服務，更快尋找車站及附近路線
- ✅ 交通快訊

| 功能 | 九巴/龍運 | 城巴 | 嶼巴 | 專線小巴 | 港鐵巴士 | 港鐵/輕鐵 | 渡輪
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| ETA: 預計到站時間 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 
| ETA: 未開出/預定班次 | ✅ | ✅* | ✅ | ✅ | ✅ | ❌️ | ✅ |
| ETA: 常規/特別班次 | ✅* | 🟡️* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | 
| ETA: 班次受阻 | ✅ | ✅* | ✅ | ✅ | ✅ | ❌️ | 🟡 |
| ETA: 班次距離車站 | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | 
| RT: 路線收費 | ✅ | ✅ | ✅ | 🟡️ | 🟡 | ❌️ | ✅ |
| RT: 雙向分段收費^ | ✅* | ✅* | ✅* | ✅ | --- | ❌️ | ❌️ | 
| RT: 樂悠咭車費 | ✅ | ✅ | ❌️ | ✅ | ✅ | ❌️ | ✅ | 
| RT: 地圖顯示 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 
| RT: 預計車程時間 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 
| RT: 路線時間表 | ✅ | ✅ | 🟡️/✅* | ✅ | 🟡️ | ❌️ | ✅ | 
| RT: 路線通告 | ✅* | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ |
| RT: 路線名稱 | ❌️ | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ |
| RT: 路線備註 | --- | ✅* | ✅* | --- | --- | --- | --- |
| RT: 特別班/路線分支 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | --- |
| RT: 特別班描述 | ✅* | ✅* | ❌️ | ❌️ | --- | --- | --- |
| RT: 轉乘優惠 | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ |
| STN: 車站通告 | --- | ✅* | --- | --- | --- | --- | --- |
| STN: 車站拓展名稱 | ✅* | ✅* | ✅* | ❌️ | ❌️ | ❌️ | --- |
| STN: 同站路線 | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌️ |
| STN: 月台/編號 | ✅ | ❌️ | ❌️ | ❌️ | ❌️ | ✅ | ❌️ |
| MISC: 輪椅位 | ✅(2x) | --- | ✅ | --- | --- | --- | --- |
| MISC: 太陽能巴士 | ✅* | ❌️ | ❌️ | --- | ❌️ | --- | --- |
| MISC: 載客量 | ✅* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | 

\* 號功能代表需要啓用相應預設關閉的專有API選項<br>
專線小巴: 主要頁面不提供分段收費資訊（看下面雙向查詢方法）<br>
港鐵巴士: 部分路線可顯示車費及時間表<br>
嶼巴: 部分路線開放數據有提供時間表，開啓專有API以得全覆蓋。<br>
\^ 雙向分段收費:<br>
&nbsp;&nbsp;\- 九巴/龍運: 路線屬性 -> 車費優惠 -> 短途分段收費資訊<br>
&nbsp;&nbsp;\- 城巴: 路線屬性 -> 備註及車費優惠: 「短途分段收費」<br>
&nbsp;&nbsp;\- 專線小巴: 路線屬性 -> 時間表 -> 專線小巴: 「車資表」<br>
&nbsp;&nbsp;\- 嶼巴: 路線屬性 -> 通告及車費 -> 車資表（只適用於部分路線）<br>
常規/特別班次顯示: 城巴僅支援與九巴/龍運之聯營路線

## 安裝使用
### 一、F-Droid （建議）
**https://repo.spookysrv.com/fdroid/repo/**

在你的 F-Droid 客户端添加此儲存庫，下載HKTransports應用程式。更新將透過 F-Droid 自動推送。<br>
建議使用最新版官方 F-Droid 2.0 客户端。
下載 F-Droid: https://f-droid.org/zh_Hant/

### 二、APK 旁載
從 Releases 頁面下載最新 APK：

**https://github.com/SpookyKipper/HKTransports/releases**

有新更新將在App內通知，請手動更新。<br>
你亦可使用類似 Obtainium 等更新追蹤器，以自動下載更新新版本。

## 建置

建置 release APK 請使用：

```sh
./buildRelease.sh full
./buildRelease.sh foss
./buildRelease.sh gplay
```
- full - all app features
- foss - reproducible builds from GitHub, KMB proprietary ETA stripped, for future use. Still connects to non-free network services tho.
- gplay - for future use

不指定 flavor 時預設建置 `full`。

輸出位置：`build/app/outputs/flutter-apk/HKTransports-v<版本>-<flavor>.apk`

## 授權
本應用程式以 GPL-3.0 授權，詳情見 [LICENSE](LICENSE)。<br>
依賴套件、數據來源授權在App內設定 -> 鳴謝 -> 開源授權 顯示

# プライバシーポリシー / Privacy Policy

Agogik（アゴーギク） · Sazame Works
制定日: 2026年12月3日 / 改定日: 2026年12月5日 / Effective: December 3, 2026 / Revised: December 5, 2026

---

## 日本語

### 1. 端末の中だけで扱うもの
- **録音**: 演奏の録音と読み込んだ音声ファイルは、端末の中に保存されます。当方のサーバーに送信することはありません。解析（楽譜や見本の録音との照合、時間の使い方と強弱の計測）もすべて端末の中で行います。利用者がレッスンのファイルとして自分で送った場合だけ、送った相手の端末に録音が渡ります（3. を参照）。
- **楽譜**: 読み込んだ MusicXML は端末の中に保存されます。
- **マイク**: 録音ボタンを押している間だけ使います。
- **生徒の一覧**: 先生が入力した生徒の名前と、生徒ごとの録音の記録は、端末の中だけに保存されます。当方のサーバーには送りません。

### 2. 共有を選んだときに送るもの
共有の初期設定はオフです。利用者が共有を選んだ演奏についてだけ、次の情報を当方のサーバー（Cloudflare Workers / D1）に送ります。

- 拍ごとのテンポ（BPM）と相対的な強弱（dB）の数列
- 曲名・作曲者名と、楽譜を識別する値（楽譜の内容から計算したハッシュ）
- 解析エンジンの版、繰り返しの扱い、照合の確度
- 共有した日（日付のみ）

**送らないもの**: 録音、氏名、メールアドレス、連絡先、位置情報、端末の識別子、広告識別子。アカウントはありません。

共有された曲線は匿名のまま、曲ごとの「解釈の分布」の表示に使います。分布に数えるのは、同じ端末からは曲ごとに最後に共有した1件だけです（新しく共有すると、前に共有した同じ曲の曲線はアプリが取り下げます）。

**公開データセットへの提供（別の選択）**: 分布への共有とは別に、初期設定はオフです。利用者が「公開データセットにも含める」を選んだ曲線だけを、研究用の公開データセット（CC BY 4.0、表示: Agogik contributors）に含めます。データセットは版ごとに Zenodo で DOI を付けて公開します。この選択はアプリの設定でいつでも変えられ、以後の版に反映されます。18歳未満の方は保護者の方と相談して選んでください。

**取り下げ**: 共有した曲線は、アプリからいつでも取り下げられます（端末に保存された取り下げ用の値で本人の曲線だけを消せます）。取り下げた曲線はサーバーから削除され、以後に公開するデータセットの版には含まれません。すでに公開された版をダウンロードした第三者の手元の複製までは消せないことをご了承ください。

### 3. レッスン（先生と生徒）
先生と生徒の間では、見本や練習の録音を「レッスンのファイル」として送り合えます。ファイルは、AirDrop・メッセージ・LINE・メールなど利用者自身が選んだ手段で、相手の端末に直接渡ります。当方のサーバーは中継せず、ファイルの中身を当方が見ることはありません。ファイルには、利用者が選んだ録音（音声）、その測定結果、先生のメモ、曲名、利用者が設定で入力した名前が含まれます。録音を送るかどうかは、送るたびに利用者が選びます。

### 4. 先生プラン（サブスクリプション）
先生プランの購入と支払いは Apple が処理します。当方は、氏名・メールアドレス・支払いの情報を受け取りません。プランが有効かどうかは、App Store の仕組みを使って端末の中で確かめます。

### 5. 第三者への提供・解析ツール
広告、トラッキング、アクセス解析のツールは使っていません。上記の公開データセットを除き、第三者に情報を提供しません。サーバーへの通信は Cloudflare を経由し、配信のために IP アドレスなどが Cloudflare で処理されますが、当方は IP アドレスを保存しません。

### 6. お問い合わせ
下記のメールアドレスまでご連絡ください。

![contact](images/contact-white.png)

---

## English

### 1. Kept on your device
- **Recordings** of your playing and imported audio files are stored on the device and never uploaded to our server. All analysis (matching with the score or with a model recording, measuring timing and dynamics) runs on the device. A recording leaves the device only when you send it yourself as a lesson file (see 3).
- **Scores** you import (MusicXML) stay on the device.
- **Microphone** is used only while recording.
- **Students**: the names a teacher enters and each student's records are stored on the device only and never sent to our server.

### 2. Sent only when you choose to share
Sharing is off by default. Only for performances you choose to share, the following is sent to our server (Cloudflare Workers / D1):

- tempo (BPM) and relative level (dB) per beat
- piece title, composer and a key that identifies the score (a hash of its musical content)
- engine version, repeat handling and match confidence
- the sharing date (day only)

**Never sent:** recordings, names, email addresses, contacts, location, device or advertising identifiers. There are no accounts.

Shared curves are anonymous and are used for each piece's distribution of interpretations. From one device, only the latest shared curve of each piece is counted (sharing a new one makes the app withdraw the earlier curve of the same piece).

**Contributing to the open dataset (a separate choice):** off by default and separate from sharing to the distribution. Only curves for which you turn on "Also include in the open dataset" are included in the open research dataset (CC BY 4.0, attribution: Agogik contributors), published in versioned releases with a DOI on Zenodo. You can change this choice in the app's settings at any time; it applies to later releases. If you are under 18, please decide together with a parent or guardian.

**Withdrawal:** you can withdraw a shared curve at any time in the app (a token stored on your device lets only you delete it). Withdrawn curves are deleted from the server and excluded from later dataset releases. Copies already downloaded by others from earlier releases cannot be recalled.

### 3. Lessons (teachers and students)
Teachers and students can send each other model and practice recordings as lesson files. A file goes directly to the other person's device
through the channel you choose (AirDrop, Messages, LINE, Mail). Our server does not relay it and we never see its content. A file contains
the recordings you chose (the audio), their measurements, the teacher's notes, the piece title and the name you entered in the settings.
You decide each time what to send.

### 4. Teacher plan (subscription)
Purchases and payment for the Teacher plan are handled by Apple. We receive no names, email addresses or payment information. Whether
the plan is active is checked on the device through the App Store.

### 5. Third parties and analytics
No advertising, tracking or analytics tools are used. Apart from the open dataset above, no information is provided to third parties. Requests pass through Cloudflare, which processes IP addresses to deliver them; we do not store IP addresses.

### 6. Contact
Please write to the address below.

![contact](images/contact-white.png)

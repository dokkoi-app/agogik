# 音楽大学・音楽教室の方へ / For conservatories and music schools

Agogik（アゴーギク） · Sazame Works

[日本語](#日本語) · [English](#english)

---

## 日本語

Agogik は、レッスンで言葉にしていた表現（ため・伸ばし・間・勢い）を、録音から目に見える形にする iPhone・iPad のアプリです。
先生の見本と生徒の演奏を照らし合わせ、どこで、どれだけ時間の使い方が違うかを拍の単位で示します。楽器はピアノとバイオリンに対応しています。

### できること

**レッスン**
- 先生が弾いた見本を録音すると、それが物差しになります。楽譜は要りません。生徒の演奏は、録音してすぐ見本と重ねて表示されます。
- 「ため」「伸ばし」「間」「勢い」を、見本と比べた割合（例：見本より 18 % 長い）で示します。定義は[表現の名前と定義](EXPRESSIONS.md)にまとめています。
- 先生は見本の録音の上に言葉（メモ）を残せます。見本と比べるどの録音にも、同じ位置にそのメモが表示されます。
- 見本とメモはファイルとして生徒に送れます（AirDrop・メッセージ・LINE・メール）。生徒は家で見本と自分の演奏を比べ、録音を先生に返せます。当方のサーバーは通りません。
- 同じ曲を何度も録ると、毎回同じ所で起きる違い（意図した表現）と、一度だけの違い（崩れ）を分けて示します。

**授業**
- 著作権と著作隣接権の切れた録音（ラフマニノフ 1921・1923年、コルトー 1919〜1925年）を同じ方法で測った曲線を収録しています。名演奏どうしの解釈の違いを、拍ごとの曲線で示せます。録音と楽譜ごとの権利の根拠は[権利の一覧](RIGHTS.md)にまとめています。
- 収録曲のほか、MuseScore・Finale・Sibelius・Dorico から書き出した MusicXML を読み込めば、任意の曲を測れます。授業で扱う録音も、端末に読み込んで測れます。

**研究**
- 拍ごとの時刻・テンポ・強弱を CSV で書き出せます。
- 利用者が共有を選んだ曲線は曲ごとの解釈の分布として集まり、そのうち公開データセットへの提供も選んだ曲線が、版ごとに CC BY 4.0 の公開データセットになります（[データの形](DATA_FORMAT.md)）。

### 手法と精度

楽譜（MusicXML）と録音を、クロマ・オンセット・音域の特徴量を使った多重解像度の動的時間伸縮（DTW）で照合し、さらに各音の倍音の立ち上がりから拍の時刻を詰めます。拍の位置は音から推測するのではなく楽譜から取るため、大きなルバートでも拍を見失いません。

実際のピアノ録音（MAESTRO と ASAP、評価用の 115 演奏・46,034 拍）で、拍の時刻のずれは中央値 8.3 ミリ秒、50 ミリ秒以内が 87.4 %でした。部屋で iPhone で録ったことを想定して残響と雑音を加えた音でも、中央値 9.3 ミリ秒です。照合に失敗した曲線（別の曲の楽譜と照らした場合など）は確度で見分け、分布から外します。

- [照合の精度（詳細）](ACCURACY.md)
- [技術論文（PDF）](../paper/agogik.pdf)

### データの扱い

- 録音と解析は端末の中だけで扱います。録音が端末の外に出るのは、利用者がレッスンのファイルとして自分で送ったときだけで、その場合も当方のサーバーは通りません。
- 公開の分布への共有は初期設定でオフです。共有を選んだ演奏だけ、曲線と曲名を送ります。氏名・アカウント・端末の識別子は送りません。
- 生徒から先生への曲線は、メッセージ・LINE・メールなど、普段使っている手段でファイルとして渡ります。当方のサーバーは中継しません。
- 詳しくは[プライバシーポリシー](PRIVACY.md)をご覧ください。

### ご相談

授業やレッスンでの利用、団体での導入、研究データの利用、収録曲についてのご相談は、下記のメールアドレスまでご連絡ください。

![contact](images/contact-white.png)

---

## English

Agogik is an iPhone and iPad app that makes the timing of a performance visible for lessons: what a teacher puts into words
(held back, lengthened, pause, moving ahead) becomes something student and teacher can see. A student's take is lined up with the
teacher's model recording, without a score, beat by beat. Piano and violin.

### What it does

**Lessons**
- The teacher records a demonstration; it becomes the measure. No score is needed. A student's take is lined up with it right after playing.
- Held back, lengthened, pause and moving ahead are shown relative to the model (e.g. 18 % more time than the model), as defined in
  [EXPRESSIONS.md](EXPRESSIONS.md).
- The teacher can pin words to moments of the model; every take compared with it shows them at the same place.
- Model and notes travel to students as a file (AirDrop, Messages, LINE, Mail); students compare at home and send takes back. No server.
- With several takes of the same passage, differences that come back every time (an intention) are told apart from one-off ones (an accident).

**Classes**
- Public-domain recordings (Rachmaninoff 1921 and 1923, Cortot 1919 to 1925) are included and measured the same way, so
  differences between great interpretations can be shown beat by beat. The legal basis for each recording and score is
  listed in [RIGHTS.md](RIGHTS.md).
- Beyond the included pieces, any MusicXML score exported from MuseScore, Finale, Sibelius or Dorico can be measured, as can
  recordings imported into the app.

**Research**
- Beat times, tempo and dynamics export as CSV.
- Curves that users choose to share form a distribution of interpretations for each piece. Those whose users also choose
  to contribute them are released as an open dataset under CC BY 4.0, version by version ([data format](DATA_FORMAT.md)).

### Method and accuracy

The score (MusicXML) and the recording are aligned with multiscale dynamic time warping over chroma, onset and register
features, and each beat time is then refined from the onsets of the partials of the notes played on it. Beat positions come
from the score, not from beat tracking, so the analysis keeps its place through free rubato.

On real piano recordings (MAESTRO with ASAP annotations; 115 test performances, 46,034 beats), the median error of the beat
times is 8.3 ms and 87.4 % of beats are within 50 ms. With room reverberation and noise added to simulate an iPhone in a
practice room, the median is 9.3 ms. Failed alignments, such as a recording matched with the wrong score, are recognised by
their confidence and left out of distributions.

- [Alignment accuracy in detail](ACCURACY.md)
- [Technical paper (PDF)](../paper/agogik.pdf)

### Data handling

- Recordings and their analysis stay on the device. A recording leaves it only when the user sends a lesson file, device to device.
- Sharing to the public distribution is off by default. Only performances the user chooses to share are sent, as curves and
  the piece title. No names, accounts or device identifiers.
- Lesson files between teacher and students travel through whatever the class already uses (AirDrop, Messages, LINE, Mail).
  Our server does not relay them.
- See the [privacy policy](PRIVACY.md).

### Contact

For use in lessons or classes, adoption by an institution, research data or the included pieces, please write to the
address below.

![contact](images/contact-white.png)

# 音楽大学・音楽教室の方へ / For conservatories and music schools

Agogik（アゴーギク） · Sazame Works

[日本語](#日本語) · [English](#english)

---

## 日本語

Agogik は、ピアノ演奏の録音を楽譜と照らし合わせ、拍ごとのテンポと強弱を曲線にする iPhone・iPad のアプリです。
「どこで走り、どこで溜めたか」を、感覚ではなく拍の単位で見られるようにします。

### できること

**レッスン**
- 先生はアプリでクラスを作成し、招待リンクを生徒に送ります。招待にも利用にも費用はかかりません。
- 生徒は練習を録音し、テンポと強弱の曲線だけを先生に送ります。録音そのものは送りません。
- 先生の端末では、生徒の曲線を名演奏や他の生徒の曲線と同じ画面で重ねて見比べられます。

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

- 録音と解析は端末の中だけで扱います。録音が端末の外に出ることはありません。
- 公開の分布への共有は初期設定でオフです。共有を選んだ演奏だけ、曲線と曲名を送ります。氏名・アカウント・端末の識別子は送りません。
- 生徒から先生への曲線は、メッセージ・LINE・メールなど、普段使っている手段でファイルとして渡ります。当方のサーバーは中継しません。
- 詳しくは[プライバシーポリシー](PRIVACY.md)をご覧ください。

### ご相談

授業やレッスンでの利用、団体での導入、研究データの利用、収録曲についてのご相談は、下記のメールアドレスまでご連絡ください。

![contact](images/contact-white.png)

---

## English

Agogik is an iPhone and iPad app that matches a recording of a piano performance with its score and draws its tempo and
dynamics beat by beat. It shows where a pianist rushes and where they take time, measured rather than felt.

### What it does

**Lessons**
- A teacher creates a class in the app and sends the invitation link to students. Inviting and using it is free.
- Students record their practice and send only the tempo and dynamics curves to the teacher, never the recording.
- On the teacher's device, a student's curve is overlaid on historical recordings and on other students' curves.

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

- Recordings and their analysis stay on the device. Recordings never leave it.
- Sharing to the public distribution is off by default. Only performances the user chooses to share are sent, as curves and
  the piece title. No names, accounts or device identifiers.
- Curves from students to their teacher travel as files through whatever the class already uses (Messages, LINE, Mail).
  Our server does not relay them.
- See the [privacy policy](PRIVACY.md).

### Contact

For use in lessons or classes, adoption by an institution, research data or the included pieces, please write to the
address below.

![contact](images/contact-white.png)

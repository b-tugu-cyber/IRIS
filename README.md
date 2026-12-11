# iris-agentic-dev キット / Kit

IRIS を Claude Code につなぐ MCP サーバー **iris-agentic-dev (iad)** の導入・更新を、このフォルダ1つで行います。
パスワードはどこにも保存しません（VS Code Server Manager に保存済みのものを iad が直接読みます）。

> 本体（exe）は InterSystems Community が配布する [iris-agentic-dev](https://github.com/intersystems-community/iris-agentic-dev)（MIT）です。
> このリポジトリには含めず、`setup.cmd` が GitHub Releases から取得して SHA256 を検証します。

## 新しい PC に入れる（社員向け・約2分）

**前提**：Git for Windows、VS Code ＋ InterSystems Server Manager に IRIS サーバーを登録済みで**パスワードも保存済み**（VS Code から一度接続できていれば OK）、Claude Code を一度起動済み。

**PowerShell に次の1行を貼り付けて Enter**（PowerShell で実行する。cmd では動かない。Claude Code の中からは実行しない）:

```powershell
$k="$env:USERPROFILE/tools/iad"; if (Test-Path "$k/.git") { git -C $k pull --ff-only } else { git clone https://github.com/b-tugu-cyber/IRIS.git $k }; & "$k/install.cmd"
```

- 初めての PC では clone、**既に入っている PC では pull** してから `install.cmd` を実行します（何度実行しても OK）
- どのフォルダで実行しても、入る場所は `C:\Users\<名前>\tools\iad` です。別の場所にしたいときは先頭を `$k="C:/IRISTest"` のように変えるだけ（区切りは `/` でも `\` でも可。チャットに貼ると `\` が消えることがあるので `/` を推奨）
- 更新元：iad 本体とスキルは [intersystems-community/iris-agentic-dev](https://github.com/intersystems-community/iris-agentic-dev) の Releases（公式リリース）、このキットのスクリプトはこのリポジトリ（`git pull`）

`install.cmd` が自動で行うこと：
1. **接続先を自動検出**：VS Code Server Manager からサーバー名・ホスト・ポート・ユーザーを、VS Code で開いたワークスペースの `objectscript.conn` からネームスペースを読み取り `config\settings.json` を作成
2. 本体のダウンロード（SHA256 検証）・読み取り専用ポリシー・MCP 登録（全プロジェクト）・推奨スキル4つ
3. IRIS に実際にログインできるか確認
4. **毎週月曜 9:00 の自動更新を ON**（本体・スキル・このキット自身を `git pull` で更新）
5. 最後に `status` を表示 → `RESULT: ALL OK` なら完了。**Claude Code を再起動**

検出が違っていた／見つからなかったときは、`config\settings.json` を直して `setup.cmd` を再実行。
`config\settings.json`・`logs\`・exe は `.gitignore` 済みで、リポジトリには入りません。

## 既に入っている PC でもう一度 install したら？

**そのまま `install.cmd` を実行して大丈夫です**（何度実行しても安全）。次を自動で行います。

| 状況 | install.cmd の動き |
|---|---|
| 同じフォルダで再実行 | 本体の破損チェック（SHA256）→ 足りない設定・スキルを補充 → 新しい版があれば更新 → status |
| **別のフォルダ**に新しく clone して実行 | 以前のフォルダを見つけて **settings.json を引き継ぎ**、MCP 登録と自動更新タスクを新しいフォルダへ切り替え。古いフォルダは「もう使っていない」と表示（自動では消さない） |
| 本体が壊れている・消えた | 検出して再ダウンロード（SHA256 検証） |
| MCP 登録や自動更新が古い場所を指している | 新しい場所に修正（他の設定・スケジュールはそのまま） |
| 自動更新がすでに ON | スケジュールを変えずにそのまま |

完全に入れ直したいときは **`install.cmd -Reinstall`**（本体を再ダウンロード、設定ファイルを書き直し〔バックアップあり〕、スキルを入れ直し）。自動更新を ON にしたくないときは **`install.cmd -NoAutoUpdate`**。

## 使い方（ダブルクリックだけ）

| ファイル | 何をするか | いつ使うか |
|---|---|---|
| `install.cmd` | インストール・修復・更新をまとめて実行（setup → update → 自動更新 ON → status） | 最初に1回。おかしいと思ったときもこれ |
| `setup.cmd` | 本体・設定・MCP登録・スキルを一括で導入し、最後に IRIS へ接続確認 | 設定を変えたとき。何度実行しても安全（足りない物だけ追加） |
| `update.cmd` | 最新版に更新（SHA256 検証 → 動作確認 → 入れ替え → スキル更新） | 手動で更新したいとき |
| `auto-update.cmd` | 毎週月曜 9:00 に自動更新する設定を **ON** | 1回だけ。OFF は下記 |
| `status.cmd` | **正常に動いているかを1画面で確認**（何も変更しない） | いつでも。更新後や不安なとき |
| `secure-atelier.cmd` | status に `logged in as UnknownUser` と出たとき：IRIS の `/api/atelier` をパスワード必須にして自分のユーザーでログインさせる。VS Code にパスワードが保存されていなければ何も変えず、ログインに失敗したら元に戻す | 必要なときだけ |

## 正常に動いたかの確認方法

1. **`status.cmd` をダブルクリック** → 最後に `RESULT: ALL OK`（緑）なら正常。`[NG]`（赤）の行が問題箇所。
   - `IRIS connection ... logged in as <ユーザー>` が出ていれば、本体・設定・パスワード・IRIS まで全部つながっている
   - `Last update check` に最後の更新結果、`Auto-update task` に自動更新の前回実行結果（result 0 = 成功）
2. **ログを見る**：`logs\iad-YYYYMM.log`（`[ERROR]` の行が失敗箇所）
3. **Claude Code の中で確認**：新しいセッションで `/mcp` → `iris-agentic-dev` が connected。
   または「iad で SELECT USER を server=<Server.Name> で実行して」と頼み、設定したユーザー名が返れば OK

コマンドで使う場合（PowerShell）:

```powershell
.\setup.cmd -VerifyOnly          # 確認だけ（何も変更しない）
.\update.cmd -CheckOnly          # 更新があるか確認だけ
.\update.cmd -Force              # 公開から7日待たずに今すぐ更新
.\update.cmd -Version 1.7.2      # 指定バージョンに入れ替え
.\update.cmd -Rollback           # 1つ前のバージョンに戻す
.\auto-update.cmd -Disable       # 自動更新を OFF
```

## 自動更新の安全装置

1. **公開から7日以上たった正式版だけ**入れる（プレリリース・下書きは無視。日数は `config\settings.json` の `MinReleaseAgeDays`）
2. **SHA256 チェックサム**が一致しなければ破棄
3. 新しい版で `--version`・ツール一覧・**IRIS への実接続（設定したユーザーでログインできるか）**を確認し、失敗したら入れ替えない
4. 旧版は `*.bak-<版>-<日時>` として2つまで保管 → `update.cmd -Rollback` で即戻せる
5. 実行中の Claude Code は旧版のまま動き続ける（再起動で新版に切り替わる）
6. 結果はすべて `logs\iad-YYYYMM.log` に記録

## 設定を変えたいとき

`config\settings.json` だけを編集して `setup.cmd` を再実行します。

| 項目 | 意味 |
|---|---|
| `Server` | 接続先（名前は VS Code Server Manager の名前と同じにする） |
| `ClaudeProjectPath` | 空 = 全プロジェクトで MCP を有効（既定）。フォルダを書くとそのプロジェクトだけ |
| `SelfUpdateKit` | 自動更新時にこのキット自身も `git pull` する（既定 true） |
| `Skills` | 入れるスキル（既定4つ：公式 agent-brief の「必要なものだけ読み込む」方針に合わせ、この環境で使うものを選択。追加は自由。スキル全体の効果は公式でも未測定。`objectscript-loop-patterns` だけは古い評価方式で常時読み込み時に −19% の報告があるため既定に入れていない） |
| `MinReleaseAgeDays` / `KeepBackups` | 自動更新の待ち日数／保管する旧版の数 |

権限（読み取り専用など）は `config\iris-agentic-dev.toml` が雛形です。既存の `~/.iris-agentic-dev.toml` は勝手に上書きしません（`setup.cmd -Force` でバックアップを取って置き換え）。

## このキットが作る・触るもの

| 場所 | 内容 |
|---|---|
| このフォルダ | 本体 exe、ログ、旧版バックアップ、`config\settings.json`（いずれも git 管理外） |
| `~/.iris-agentic-dev.toml` | 権限ポリシー（書き込み系は閉じている） |
| `%APPDATA%\iris-agentic-dev\servers.json` | 接続先（`credential: server-manager`、パスワードなし） |
| `~/.config/Cursor/User/settings.json` | iad が VS Code のコメント付き設定を読めない問題の回避用（パスワードなし） |
| `~/.claude.json` | MCP 登録（変更前に `.bak-日時` を作成） |
| `~/.claude/skills/<名前>/` | スキル（iad は `%APPDATA%\Claude\skills` に書くが Claude Code はそこを読まないため、キットが移動する） |
| タスクスケジューラ | `iris-agentic-dev auto-update`（auto-update.cmd を実行した場合のみ） |

## フォルダを移動・名前変更したとき

移動先で **`setup.cmd` を1回実行**するだけです。Claude Code の MCP 登録（`~/.claude.json`、該当の `command` だけを書き換え・バックアップあり）と自動更新タスクの実行パス（スケジュールはそのまま）を新しい場所に直します。`status.cmd` は古い場所を指していると `[NG] ... points to old location` と表示します。直した後は Claude Code を再起動してください。

## うまくいかないとき

- **IRIS connection: FAILED** → 理由と直し方がその行に出ます。「IRIS does not answer」のときは **この PC の IRIS（名前・Web ポート・起動中か）** も表示されるので、
  ポートが違えば `config\settings.json` の `Server.Port`（必要なら `Namespace` も）を直して `setup.cmd` を再実行（servers.json などは settings.json に合わせて自動更新、バックアップあり）。
  IRIS が STOPPED なら起動する。

- **7. IRIS connection: FAILED** → IRIS が起動しているか、VS Code の Server Manager でサーバーを右クリック → Reconnect してパスワードを保存し直す
- ツールを呼ぶときは **`"server": "<Server.Name>"` を必ず指定**（既定の接続先はありません）
- 既知の問題と回避策は [docs/KNOWN-ISSUES.md](docs/KNOWN-ISSUES.md)

---

# Монгол: товч заавар

- **Шинэ PC-д суулгах (ажилтнуудад)**: VS Code Server Manager-д IRIS серверээ бүртгэж нууц үгээ хадгалсан байх. PowerShell-д дээрх 1 мөрийг (`$k=...`) хуулж ажиллуулна (cmd-д ажиллахгүй). Анхны PC дээр clone, аль хэдийн суусан PC дээр pull хийгээд `install.cmd`-ийг ажиллуулна. Хаана ажиллуулсан ч `C:\Users\<нэр>\tools\iad`-д суна; өөр газар бол `$k="C:\IRISTest"` гэж өөрчилнө. Шинэчлэл: binary болон skill нь intersystems-community/iris-agentic-dev-ийн Releases-ээс, kit-ийн script нь энэ repository-оос (`git pull`). Серверийн мэдээллийг VS Code-оос **автоматаар** уншиж, суулгаад, долоо хоног бүрийн автомат шинэчлэлийг асааж, эцэст нь `RESULT: ALL OK` гарна. Дараа нь Claude Code-ийг дахин эхлүүлнэ. exe, `settings.json`, `logs\` нь git-д орохгүй.
- **`setup.cmd`** — эхний удаа нэг удаа давхар товшино. Binary, тохиргоо, MCP бүртгэл, skill-ийг суулгаад IRIS-тэй холбогдож шалгана. Дахин ажиллуулсан ч аюулгүй.
- **`update.cmd`** — шинэ хувилбар руу шинэчилнэ (SHA256 шалгах → ажиллагааг шалгах → солих → skill шинэчлэх).
- **`auto-update.cmd`** — долоо хоног бүрийн Даваа 9:00-д автомат шинэчлэлийг асаана. Унтраах: `auto-update.cmd -Disable`.
- **`secure-atelier.cmd`** — status-д `logged in as UnknownUser` гарвал: IRIS-ийн `/api/atelier`-ийг нууц үгтэй болгож өөрийн хэрэглэгчээр нэвтрүүлнэ. VS Code-д нууц үг хадгалагдаагүй бол юу ч өөрчлөхгүй, нэвтрэлт амжилтгүй бол хуучин тохиргоог сэргээнэ.
- **`status.cmd`** — хэвийн ажиллаж байгааг нэг дэлгэцээр шалгана (юу ч өөрчлөхгүй). Төгсгөлд `RESULT: ALL OK` (ногоон) гарвал хэвийн, `[NG]` (улаан) мөр нь асуудалтай хэсэг. Дэлгэрэнгүйг `logs\`-ээс харна.
- Аюулгүй байдал: гарснаас хойш 7 хоног болсон албан хувилбар л суулгана, SHA256 таарахгүй бол устгана, IRIS-тэй холбогдож чадахгүй бол солихгүй, хуучин 2 хувилбарыг хадгалж `update.cmd -Rollback`-ээр шууд буцаана. Бүх үр дүн `logs\`-д бичигдэнэ.
- **Аль хэдийн суусан PC дээр дахин install хийвэл**: `install.cmd`-ийг шууд ажиллуулж болно (хэдэн удаа ч аюулгүй). Binary эвдэрсэн эсэхийг SHA256-аар шалгаж, дутуу тохиргоо/skill-ийг нөхөж, шинэ хувилбар байвал шинэчилнэ. Өөр хавтсанд шинээр clone хийсэн бол хуучин хавтсаас `settings.json`-ийг авч, MCP бүртгэл болон автомат шинэчлэлийг шинэ хавтас руу шилжүүлнэ (хуучин хавтсыг автоматаар устгахгүй). Бүрэн дахин суулгах: `install.cmd -Reinstall`. Автомат шинэчлэлийг асаахгүй: `install.cmd -NoAutoUpdate`.
- **Хавтсыг зөөсөн/нэрийг өөрчилсөн бол**: шинэ байршилд `setup.cmd`-ийг нэг удаа ажиллуулна. MCP бүртгэл болон автомат шинэчлэлийн task-ийн замыг шинэ байршил руу засна (бусад тохиргоо өөрчлөгдөхгүй). Дараа нь Claude Code-ийг дахин эхлүүлнэ.
- Тохиргоог өөрчлөх бол зөвхөн `config\settings.json`-ийг засаад `setup.cmd`-ийг дахин ажиллуулна. Нууц үг хаана ч хадгалагдахгүй.

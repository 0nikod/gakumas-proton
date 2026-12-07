# Linux で『学園アイドルマスター』を動かす方法

[简体中文](README.md) · [English](README.en.md) · **日本語**

![Linux での動作例](images/example.jpg)

## 自分の環境に合わせて変更する箇所

スクリプトや設定を使う前に、以下を自分の環境に合わせて変更してください。

* `dmmgameplayer-uri`：ボトル名が異なる場合は `DMM_BOTTLE` の既定値、ランナーが異なる場合は `runner` のパス、DMM のインストール先が異なる場合は `DMMGamePlayer.exe` のパスを変更します。

* `Gakumas.cmd`：ツールの保存先が異なる場合は `DRIVER` と `LAUNCHER` を変更します。ドライバー名が変わった場合は、ドライバーファイル名、すべてのサービス名、レジストリ上のサービスパスもそろえて変更します。

* `GakumasDirectLauncher.cmd`：DMM のログの保存先が異なる場合は `LOG` を変更します。

* Bottles のショートカット：`/d /c "C:\GakumasTools\Gakumas.cmd"` を実際のツール保存先に合わせます。パスを囲む半角のダブルクォートは残してください。

* ゲームディレクトリへのシンボリックリンクと、Flatpak にアクセスを許可するパスを、実際の NTFS 上のゲームディレクトリに合わせてください。

---

## このガイドで解決すること

1. **ドライバーの読み込み**：学マスはデバッガー対策用ドライバー `usrdrv017764.sys` を使います。未設定のままゲームが `NtLoadDriver` で直接読み込もうとすると起動できません。同じ Wine セッション内で、サービス コントロール マネージャー（SCM、`sc.exe` / `winedevice` 経由）を使って元のドライバーを事前に読み込み、`RUNNING` 状態にします。

2. **外部ブラウザーでログインしても反応がない**：`flatpak run` で `dmmgameplayer://` のコールバックを転送すると、新しいサンドボックスが起動し、既存の DMM インスタンスに届きません。`flatpak enter` で DMM が動作しているサンドボックスに入り、引き継いだ古い Wine の内部ソケット変数を解除します。

3. **普段は DMM を開かずにワンクリックで起動**：DMM の Play Assist は互換性の問題でエラーになることがあります。スクリプトが DMM の `dll.log` に保存された最新の起動引数を読み取り、ゲームを直接起動します。

4. **NTFS 上のゲームファイルを共用**：Windows 側でインストール済みのゲームファイルを再利用し、そのディレクトリだけを Bottles のサンドボックスから参照できるようにします。

---

このガイドでは Bottles（Flatpak ID：`com.usebottles.bottles`）と `DW-Proton` を使います。

## ボトルの基本設定

### DMM GAMES PLAYER をインストールする

まずボトルを作成します。ここでは `DMMGamePlayer` という名前にします。

1. ボトルの詳細画面で「依存関係」（Dependencies）を開き、`webview2`、`powershell`、`vcredist2022` をインストールします。

2. ボトルのディレクトリを開き、PowerShell のプロファイル `drive_c/Program Files/PowerShell/7/profile.ps1` を探します。

編集前にファイルをバックアップしてください。

`Function Get-CIMInstance` を探し、以下に置き換えます。

```powershell
# Modify
Function Get-CIMInstance (
    [parameter(mandatory)]
    [string]$classname,
    [string[]]$property="*",
    [string]$filter
)
{
    if ($classname -ieq "Win32_Process") {
        Get-Process | ForEach-Object {
            [PSCustomObject]@{
                ProcessId = $_.Id
                Name = $_.ProcessName + ".exe"
                Path = $_.Path
            }
        }
        return
    }

    Get-WMIObject $classname -property $property -filter $filter
}
```

3. <https://player.games.dmm.com/> から DMM GAMES PLAYER をダウンロードしてインストールします。環境によっては、日本の VPN 接続先や User-Agent の変更が必要になる場合があります。

対象のボトル（このガイドでは `DMMGamePlayer`）に DMM GAMES PLAYER と依存関係を入れたら、次を設定します。

1. **環境変数**

* `WINE_SERVICES_SESSION0=1` を設定し、`services.exe` と `winedevice.exe` が Windows のセッション 0 で動くようにします。
* `WINEPATH` に、使用中のランナーに同梱されている Windows 用 ICU DLL のディレクトリを指定します。
```text
Z:\home\<username>\.var\app\com.usebottles.bottles\data\bottles\runners\DW-Proton Latest\files\lib\wine\icu\x86_64-windows
```

2. **DLL オーバーライド**
* `icu=b` を設定します。組み込みの ICU を使うことで、DMM の Play Assist が ICU の初期化時にクラッシュするのを回避します。

3. **standalone 環境スクリプトのエクスポート**
* 外部ブラウザーのコールバック用スクリプトには、Bottles が生成する `standalone` 環境ファイルが必要です。ボトルのルートにない場合は、`flatpak run --command=bottles-cli com.usebottles.bottles standalone -b <BOTTLE_NAME>` で生成します。

> **注意：** セッションの初期化に関わる環境変数を変更したときは、ボトル内のプログラムをすべて通常の手順で終了してから再起動してください。ゲームの実行中に `wineserver` を強制終了しないでください。

## 外部ブラウザーのログインコールバックを修正する

`dmmgameplayer://` の URL を Bottles 内の DMM GAMES PLAYER に渡すため、`xdg-mime` でハンドラーを登録します。

転送用スクリプトを `~/.local/bin/dmmgameplayer-uri` に置き、権限を `700` に設定します。次に、`~/.local/share/applications/dmmgameplayer.desktop` を作成します。

```ini
[Desktop Entry]
Type=Application
Name=DMM GAMES PLAYER
Exec=/home/<username>/.local/bin/dmmgameplayer-uri %u
MimeType=x-scheme-handler/dmmgameplayer;
NoDisplay=true
Terminal=false
```

プロトコルハンドラーを登録し、関連付けを確認します。

```bash
xdg-mime default dmmgameplayer.desktop x-scheme-handler/dmmgameplayer
xdg-mime query default x-scheme-handler/dmmgameplayer
```

DMM GAMES PLAYER のログインボタンを押し、外部ブラウザーでログインを完了します。

ログイン後、学マスをダウンロードして一度起動してください。このとき、Play Assist がエラーを表示して終了することがあります。

## ドライバーを事前に読み込み、直接起動を設定する

まずドライバーをコピーします。ゲームは起動時に `C:\windows\system32\usrdrv017764.sys` を展開し、終了時に削除することがあります。完全なファイルを取得し、ボトル内の `C:\GakumasTools\usrdrv017764.sys` にコピーしてください。

* **SHA-256：** `64035e86735d0c01e0eb0862def6a48f012ec0a8e701874092ee1506ab65d273`

`Gakumas.cmd` と `GakumasDirectLauncher.cmd` を自分の環境に合わせて編集し、両方とも `C:\GakumasTools\` に置きます。

## Bottles に起動用ショートカットを追加する

`DMMGamePlayer` ボトルにプログラムを追加します。

* **名前：** `Gakumas`

* **実行ファイル：** `drive_c/windows/system32/cmd.exe`

* **起動引数（パスは必ず半角のダブルクォートで囲む）：**

```text
/d /c "C:\GakumasTools\Gakumas.cmd"
```

このプログラムの起動オプションで、コンソールを非表示にできます。

---

## 注意事項

1. 登録済みのプログラムをコマンドラインから起動する場合は、標準の `flatpak run --command=bottles-cli` を使います。Xdp typelib が使えない GUI サンドボックスから CLI を直接呼び出したり、Wine セッションが動作中に `flatpak run` でサービス用の別サンドボックスを起動したりしないでください。

```bash
flatpak run --command=bottles-cli com.usebottles.bottles run -b DMMGamePlayer -p Gakumas
```

（追記予定）

---

## 次回以降の起動とアップデート

これで学マスのインストールは完了です。次回からは Bottles を開き、**Gakumas** を選べば起動できます。

キャッシュされた起動引数の有効期限が切れて認証エラーが出たら、同じボトルで **DMM** を開き、ゲームの起動ボタンを一度押して起動記録を更新します。Play Assist がエラーで終了しても、`drive_c/users/steamuser/AppData/Roaming/dmmgameplayer5/logs/dll.log` が更新されていれば、**Gakumas** のショートカットから起動し直してください。

ゲームのアップデートは DMM GAMES PLAYER から行ってください。

---

## オプション：NTFS 上のゲームファイルを再利用する

ストレージはまだ高いので、Windows 側に学マスが入っているなら、そのゲームファイルを共用できます。Wine 内の Windows パスは変えず、`gakumas/` を Linux のシンボリックリンクでマウント先の NTFS ディレクトリに向けるのが確実です。

### 1. NTFS パーティションをマウントする

マウント手順はここでは省略します。使用している Linux ディストリビューション向けの手順を参照してください。

### 2. Flatpak に必要最小限のアクセスを許可する

Bottles は Flatpak のサンドボックス内で動作します。NTFS 上のゲームディレクトリだけにアクセスを許可します。

```bash
flatpak override --user \
  --filesystem='/mnt/ntfs/gakumas' \
  com.usebottles.bottles
```

### 3. ボトル内にシンボリックリンクを作成する

既定のパスは `C:\users\steamuser\gakumas` です。もとのローカルディレクトリをバックアップするか取り除いてから、`drive_c/users/steamuser/gakumas` を `/mnt/ntfs/gakumas` へのシンボリックリンクに置き換えます。Windows 側からは従来と同じパスに見えるので、DMM のインストール設定を変更したり、新しいドライブ文字を割り当てたりする必要はありません。

---

### トラブルシューティング

| 症状 | 最初に確認すること |
| --- | --- |
| **CMD が `C:GakumasToolsGakumas.cmd` を認識しない** | Bottles の起動引数で、パスを囲む半角のダブルクォートが抜けていないか、エスケープが正しいかを確認してください。 |
| **CMD の終了コードは 0 だが、ゲームのプロセスがすぐに消える** | 終了コード 0 だけでは起動成功と判断できません。同じセッションで `usrdrv017764` が実際に `RUNNING` になっているかを確認し、`Player.log` とゲーム画面もチェックしてください。 |
| **SCM で RPC 1726 が出る、またはサービスのパスが一致しない** | コマンドが別の Flatpak サンドボックスではなく、もとのサンドボックスで実行されているかを確認してください。Wine プレフィックスとレジストリの `ImagePath` も確認します。実行中のサービスを自動で削除・再作成しないでください。 |
| **ブラウザーでの認証は成功したが、DMM のウィンドウが反応しない** | `~/.local/bin/dmmgameplayer-uri --check` で対象の PID と Wine プレフィックスを確認します。`flatpak enter` で既存のサンドボックスに入り、古い `WINESERVERSOCKET` 変数を解除できているかを確認してください。 |
| **ゲーム内で認証エラーが出る** | キャッシュされた記録を読み取れても、トークンが有効とは限りません。同じボトルで DMM を開いてもう一度起動を試し、`dll.log` を更新します。`drive_c/users/steamuser/AppData/Roaming/dmmgameplayer5/logs/dll.log` に `Execute of:: gakumas exe: C:\\users\\steamuser\\gakumas\\gakumas.exe dir:C:\\users\\steamuser\\gakumas arg:/viewer_id=1234 /onetime_token=12345678 /open_id=123456 /pf_access_token=1234567890 admin: true` のような行があるか確認してください。 |

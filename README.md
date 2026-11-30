.📄

## Wi-Fi によるバックライト設定の切り替え

Hammerspoon の起動時と SSID の変更時に、登録した Wi-Fi では `com.apple.CoreBrightness` の `LEBacklightMode` に整数 `0` を書き込み、他の Wi-Fi ではキーを削除する。SSID の登録がある場合、切断中と SSID を取得できない間は設定を維持する。

1. `sudo visudo -f /etc/sudoers.d/hammerspoon-backlight` で、この Mac のユーザーに次の2操作を許可する。別のユーザーで使う場合は `naotone` をそのアカウントの短い名前に置き換える。

   ```sudoers
   naotone ALL=(root) NOPASSWD: /usr/bin/defaults write com.apple.CoreBrightness LEBacklightMode -int 0
   naotone ALL=(root) NOPASSWD: /usr/bin/defaults delete com.apple.CoreBrightness LEBacklightMode
   ```

2. `mkdir -p ~/.config/hammerspoon` でディレクトリを作り、`~/.config/hammerspoon/backlight-ssids` に対象 SSID を1行ずつ書く。名前は大文字・小文字や空白も含めて完全一致で判定する。ファイルが空または空行のみなら、起動・リロード時に Wi-Fi の接続状態にかかわらずキーを削除する。ファイルが存在しない場合や読み込めない場合は設定を維持する。
3. macOS の位置情報サービスで Hammerspoon に SSID の取得を許可する。Hammerspoon が一覧に出ない場合は、Hammerspoon Console で `hs.location.get()` を一度実行すると許可を要求できる。SSID の登録後や変更後は Hammerspoon の「Reload Config」で読み込む。

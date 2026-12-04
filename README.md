# FlClash AppImage

基于上游官方 AppImage，启动入口会检查 TUN helper 所需状态；缺失或核心版本不一致时，通过 polkit 完成一次设置。

```sh
./update-flclash.sh
```

产物作为 GitHub Release 附件发布，不加入 Git 仓库。

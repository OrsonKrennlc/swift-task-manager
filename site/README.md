# TaskManager 官网

使用 Mosaik 主题的中英双语 GitHub Pages 站点，通过 `.github/workflows/pages.yml` 从 `site/` 目录构建并发布。

线上地址：<https://www.orsonkrennlc.cc.cd/swift-task-manager/>（中文）· <https://www.orsonkrennlc.cc.cd/swift-task-manager/en/>（English）

## 本地预览

```bash
cd site
bundle install
bundle exec jekyll serve --baseurl ""
```

打开 <http://127.0.0.1:4000/>。`_config.yml` 里的 `baseurl` 是 `/swift-task-manager`（用于线上子路径），本地预览时需要用 `--baseurl ""` 覆盖。

## 结构

- `index.md`、`en/index.md`：中英文首页（hero、功能图文、功能网格、FAQ）
- `docs/`、`en/docs/`：安装、功能、后台助手、源码构建文档
- `support.md`、`privacy.md` 与 `en/` 下对应页：支持与隐私页
- `_data/`：`i18n.yml`（界面文案）、`navigation.yml`（导航）、`docs.yml`（文档目录）
- `_includes/theme/`、`_layouts/`：覆盖主题 include/layout，实现中英切换、hreflang 与本地化导航
- `assets/site/site.css`：Mosaik 的桌面截图布局与语言切换样式
- `assets/site/screenshots/`：按语言与浅/深色成对的 v0.2.3 真窗口截图

主题固定为 `mosaikplayer/jekyll-theme-mosaik@9767445dd8f7d12160912f25a78ad77d92b7eadb`。

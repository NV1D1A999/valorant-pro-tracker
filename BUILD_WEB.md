# VALORANT PRO TRACKER — Web 构建说明（BUILD_WEB）

> **状态声明**：本文只说明构建与部署方法。本项目**未部署到任何线上地址**，也没有绑定域名；部署需用户自行操作服务器或静态托管。

## 1. 构建命令

```bash
cd ~/workspace/projects/valorant-pro-tracker
~/sdk/flutter/bin/flutter build web --release
```

- Flutter SDK：3.24.0（`~/sdk/flutter`），Dart 3.5.0。
- 如需指定子路径部署（例如挂在 `https://example.com/tracker/` 下），加参数：
  ```bash
  flutter build web --release --base-href /tracker/
  ```
  默认 `--base-href /`，即部署在域名根目录。`web/index.html` 里的 `<base href="$FLUTTER_BASE_HREF">` 会在构建时被替换。

## 2. 构建验证（2026-12-03，本机实测）

| 项目 | 结果 |
|---|---|
| 构建命令 | `flutter build web --release` |
| 结果 | ✅ 成功（`✓ Built build/web`，编译约 52 秒） |
| 产物位置 | `build/web/`（项目根目录下） |
| 产物总大小 | **24,129,647 字节（约 23.0 MiB / 24 MB）**，共 30 个文件 |
| 关键文件 | `build/web/index.html`（1,227 字节）、`build/web/main.dart.js`（2.6 MB）、`build/web/flutter.js`、`build/web/canvaskit/`、`build/web/assets/`、`build/web/icons/`、`build/web/favicon.png`、`build/web/manifest.json` |
| `flutter analyze` | ✅ No issues found |

> 注意：`build/` 目录为构建产物，一般不提交 Git；重新部署前重新构建即可。

## 3. 部署到静态托管

`build/web/` 是纯静态文件，可直接部署到任何静态托管 (前端本身不需要
服务器来托管); 但 v1.2 起 APP 的查询功能**必须有云端后端**
(`../valorant-pro-tracker-backend`) 才能用: 用户在 APP 设置页填入
后端地址并登录后才能查询, 未配置后端时查询直接拒绝. 部署网页版时
请同时部署好后端, 并确认浏览器能访问到后端地址 (注意跨域/CORS
与 HTTPS 证书):

- **GitHub Pages / Netlify / Vercel / Cloudflare Pages**：把 `build/web/` 整个目录作为发布目录上传（或由 CI 跑 `flutter build web --release` 后发布）。
- **对象存储 + CDN**（如阿里云 OSS、腾讯云 COS）：把 `build/web/` 全部文件上传到 Bucket，开启静态网站托管，首页设为 `index.html`。
- **本地预览**（部署前自测）：
  ```bash
  cd build/web
  python3 -m http.server 8000
  # 浏览器打开 http://localhost:8000
  ```
  ⚠️ 不要用 `file://` 直接打开 `index.html`，Flutter Web 需要 HTTP 服务才能加载资源。

## 4. 部署到 Nginx（自有服务器）

```nginx
server {
    listen 80;
    server_name tracker.example.com;   # 改成自己的域名

    root /var/www/valorant-pro-tracker;  # build/web/ 的内容复制到这里
    index index.html;

    # SPA 路由回退：所有未知路径都返回 index.html（见 §5）
    location / {
        try_files $uri $uri/ /index.html;
    }

    # 版本化资源可长期缓存；入口文件不缓存（见 §6）
    location ~* \.(js|css|png|jpg|jpeg|svg|woff2?|ttf|wasm)$ {
        expires 1y;
        add_header Cache-Control "public, immutable";
    }
    location = /index.html {
        add_header Cache-Control "no-cache";
    }
}
```

部署步骤：
```bash
# 1. 构建
flutter build web --release
# 2. 上传 build/web/ 全部内容到服务器目录
rsync -av --delete build/web/ user@server:/var/www/valorant-pro-tracker/
# 3. 重载 Nginx
ssh user@server 'sudo nginx -t && sudo systemctl reload nginx'
```

## 5. SPA 路由注意点

- Flutter Web 是**单页应用（SPA）**：路由（如 `/match/xxx`、`/player/yyy`）只存在于浏览器地址栏，服务器上并没有对应的真实文件。
- **必须配置回退（fallback）**：任何不存在的路径都要返回 `index.html`，由 Flutter 的路由接管，否则刷新页面或直接访问深链接会报 404。
  - Nginx：`try_files $uri $uri/ /index.html;`
  - Apache：`FallbackResource /index.html` 或 `.htaccess` 写 RewriteRule。
  - Netlify：在发布目录放 `_redirects` 文件，内容 `/* /index.html 200`。
  - Vercel：`vercel.json` 里配 `"rewrites": [{ "source": "/(.*)", "destination": "/index.html" }]`。
  - GitHub Pages：无服务端回退，需把 `index.html` 复制一份为 `404.html` 作为变通方案。
- 若用 `--base-href /tracker/` 部署在子路径，回退目标也要对应写成 `/tracker/index.html`。
- 本项目使用浏览器默认的 URL 策略；深链接分享时接收方打开的是同一份 `index.html`，由应用内路由解析。

## 6. 缓存注意

- **`index.html` 必须不缓存**（`Cache-Control: no-cache`）：它是入口文件，每次发版后内容可能变化（引用的 `main.dart.js` 文件名带 hash，入口不变则旧页面可能引用不到新文件）。
- **带 hash 的静态资源可长期缓存**：`main.dart.js`、`assets/`、`canvaskit/` 下的文件名含内容 hash，内容一变文件名就变，旧文件不会被错误复用；可设 `Cache-Control: public, max-age=31536000, immutable`。
- **发版后用户仍看到旧版**：一般是 `index.html` 被缓存或 Service Worker 旧缓存未更新。处理方法：
  1. 确认 `index.html` 已设 `no-cache`；
  2. 让用户强制刷新（Ctrl+F5 / Cmd+Shift+R）；
  3. 仍不行时清掉浏览器缓存或等 Service Worker 自动更新（Flutter Web 默认注册 Service Worker，新版本部署后会在下次访问时更新）。
- **不要缓存 `version.json` / `flutter_service_worker.js`**（如存在）：它们是版本探测文件，应设 `no-cache`。

## 7. 相关文档

- iOS 构建说明：`BUILD_IOS.md`
- 项目说明：`README.md`

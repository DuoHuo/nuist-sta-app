# 校园地图小程序

基于 Flutter + MapLibre 的原生校园地图模块（`lib/mini_apps/campus_map/`），提供校园底图浏览、建筑/地点/通用地物搜索与详情、实拍图集、建筑 3D 模型、课表直达教室以及校园小公交实时位置。

## 网络连接与校外 VPN 代理

- **后端地址**：默认从 `lib/core/config/campus_config.dart` 的 hex 配置解码得到（`duohuo.org.cn` 地图子域，HTTPS），API 根路径为 `{地图后端地址}/api/v1`。
- **同源瓦片代理**：MapLibre 的瓦片、样式、字形和精灵资源统一走 API 同源 `/martin/*` 代理（避免真机网络拦截 Martin 独立端口）；客户端会自动把旧式 `localhost:3000` 或独立端口地址归一到 `{API}/martin/*`。
- **校外访问（`CampusMapProxy`）**：`campus_map_proxy.dart` 在本机启动 `127.0.0.1` 随机端口环回代理，通过 `CampusTransport` / 内置 Rust VPN 转发地图静态资源与 API 请求（带路径白名单防 SSRF，仅放行 `/martin/`、`/glyphs/`、`/admin/`、`/photos/`、`/models/`、`/api/v1/`，并带 32 MiB 磁盘缓存）。Android release NSC 已同步放行 `127.0.0.1`，见 [校园地址与密钥](../../../docs/configuration.md)。

### 本地联调

```bash
adb reverse tcp:8080 tcp:8080
adb reverse tcp:3000 tcp:3000   # 若本地直连 Martin
flutter run --dart-define=CAMPUS_API_BASE_URL=http://127.0.0.1:8080
```

`CAMPUS_API_BASE_URL` 仅用于本地联调覆盖，默认值始终来自 `campus_config.dart`。

## 后端接口契约

几何接口返回原始 GeoJSON，其余接口统一解析 `{code, message, data}`：

| 功能 | 接口 |
|---|---|
| 地图配置 | `GET /api/v1/map/config` |
| 建筑列表与搜索 | `GET /api/v1/buildings?q=` |
| 建筑详情（含楼层、入口） | `GET /api/v1/buildings/:id` |
| 建筑轮廓几何 | `GET /api/v1/buildings/:id/geometry`（最大并发 6） |
| 建筑实拍图集 | `GET /api/v1/buildings/:id/photos` |
| 建筑 3D 模型 | `GET /api/v1/buildings/:id/model` |
| 室内楼层要素 | `GET /api/v1/floors/:floorId/features` |
| 地点（POI）搜索与详情 | `GET /api/v1/pois`、`GET /api/v1/pois/:id` |
| 通用地物列表与详情 | `GET /api/v1/features`、`GET /api/v1/features/:id` |
| 路径规划 | `POST /api/v1/route` |
| Wi-Fi 定位 / 指纹（已封装，暂未开放采集页） | `POST /api/v1/locate/wifi`、`GET/POST /api/v1/fingerprints` |

校园小公交实时追踪由 `shuttle_api.dart` / `shuttle_controller.dart` / `shuttle_map_layer.dart` 独立拉取公开页面与状态接口，在地图图层上做节流插值更新。

## 渲染与交互边界

- **底图与自绘图层**：道路、水系、建筑与绿地来自 Martin 矢量瓦片（最高 14 级，更高缩放由 MapLibre 过采样）；管理台新提交的通用地物由 App 自绘（`campus-features-*`），确保录入后立刻可见。
- **点击命中顺序**：`房间 → 建筑 → 通用地物 → 街景`。楼宇轮廓以近透明图层（`fillOpacity: 0.01`）充当点击热区，`featureTapsTriggersMapClick` 必须保持 `true`。
- **深链详情页**：建筑（`building_id`）、地点（`poi_id`）和通用地物（`feature_id`）共用 `/place/:placeId` 详情路由，可直接深链或从课表跳入，不依赖地图页是否已打开。只有 OSM 底图、未进业务库的地物无法打开详情。
- **标注与降级**：底图中文名按 `name:nonlatin → name → name:latin` 回退，业务命名建筑以蓝色标注层展示并去重；Sprite/字形不可达时自动降级丢弃，不影响底图主体。
- **当前空态项**：室内楼层与 Wi-Fi 指纹在真实库中暂为空，客户端保持空态不造假数据；街景目前仅后端预留 `splat_scene_id`，前端保持占位页。
- **主题**：地图底图和压在底图上的状态栏图标维持浅色，外围面板、浮层与弹层跟随系统明暗主题。

## 运行测试

```bash
flutter test \
  test/campus_map_api_test.dart \
  test/campus_map_logic_test.dart \
  test/campus_map_proxy_test.dart \
  test/campus_map_test.dart
```

独立构造 `CampusMapPage()` 默认使用空数据源以方便组件测试；实际运行时由 `campus_map_manifest.dart` 注入真实 API。

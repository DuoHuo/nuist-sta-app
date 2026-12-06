# 校园地图小程序

基于 Flutter + MapLibre 的原生校园地图模块（`lib/mini_apps/campus_map/`），提供底图浏览、建筑/地点/通用地物搜索与详情、实拍图集、建筑 3D 模型、课表直达教室以及校园小公交实时位置。

## 网络连接与校外代理

后端地址默认从 `lib/core/config/campus_config.dart` 的 hex 配置解码得到（`duohuo.org.cn` 的 HTTPS 地图子域），API 根路径为 `{地图后端地址}/api/v1`。瓦片、样式、字形和精灵资源统一走 API 同源的 `/martin/*` 代理，避免真机网络拦截 Martin 独立端口；客户端会把旧式 `localhost:3000` 或独立端口地址自动归一到 `{API}/martin/*`。

校外访问靠 `campus_map_proxy.dart` 的 `CampusMapProxy`：在本机 `127.0.0.1` 随机端口起一个环回代理，通过 `CampusTransport` 和内置 Rust VPN 转发地图资源与 API 请求。代理做了路径白名单（只放行 `/martin/`、`/glyphs/`、`/admin/`、`/photos/`、`/models/`、`/api/v1/`）防 SSRF，并带 32 MiB 磁盘缓存。Android release NSC 也已同步放行 `127.0.0.1`，见 [校园地址与密钥](../../../docs/configuration.md)。

本地联调时可以用 `CAMPUS_API_BASE_URL` 临时覆盖后端地址：

```bash
adb reverse tcp:8080 tcp:8080
adb reverse tcp:3000 tcp:3000   # 本地直连 Martin 时需要
flutter run --dart-define=CAMPUS_API_BASE_URL=http://127.0.0.1:8080
```

## 后端接口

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
| Wi-Fi 定位与指纹（已封装，暂无采集页） | `POST /api/v1/locate/wifi`、`GET/POST /api/v1/fingerprints` |

校园小公交实时位置由 `shuttle_api.dart`、`shuttle_controller.dart` 和 `shuttle_map_layer.dart` 拉取公开页面与状态接口，在地图图层上做节流插值更新。

## 渲染与交互说明

- 道路、水系、建筑和绿地来自 Martin 矢量瓦片（最高 14 级，更高缩放由 MapLibre 过采样）；通用地物（道路、绿地、广场等）视觉也由底图瓦片渲染，App 仅挂载三层近透明（0.01 不透明度）的命中层（`campus-features-fill` / `campus-features-line` / `campus-features-point`）供点击查询。
- 点击命中按「房间 → 建筑 → 通用地物 → 街景」顺序查询。楼宇轮廓以近透明图层（`fillOpacity: 0.01`）充当点击热区，`featureTapsTriggersMapClick` 必须为 `true`。
- 建筑（`building_id`）、地点（`poi_id`）和通用地物（`feature_id`）共用 `/place/:placeId` 详情路由，可直接深链或从课表跳转，不依赖地图页是否打开。只有 OSM 底图、未进业务库的地物无法点开详情。
- 底图中文标注按 `name:nonlatin → name → name:latin` 回退，业务命名建筑以蓝色标注层展示并去重；Sprite 或字形不可达时降级丢弃，不影响底图主体。
- 室内楼层与 Wi-Fi 指纹在真实库中暂为空，保持空态不造假数据；街景目前只有后端预留的 `splat_scene_id`，前端为占位页。
- 地图底图和压在上面的状态栏图标保持浅色，外围面板、浮层和弹层跟随系统明暗主题。

## 测试

```bash
flutter test \
  test/campus_map_api_test.dart \
  test/campus_map_logic_test.dart \
  test/campus_map_proxy_test.dart \
  test/campus_map_test.dart
```

直接构造 `CampusMapPage()` 默认使用空数据源，方便组件测试；实际运行由 `campus_map_manifest.dart` 注入真实 API。

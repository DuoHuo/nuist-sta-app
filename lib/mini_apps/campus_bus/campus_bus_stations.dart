import 'campus_bus_models.dart';

/// 校园小公交 14 座普通环线双向站点（按环路顺时针顺序排列，最终 WGS84 坐标）。
///
/// 依据 2026 年 3 月校园小公交路线与站点调整方案：
/// 原「人才公寓」更名为「人才公寓南门」，并在「人才公寓南门」与「明德楼」之间
/// （家属宿舍与教职工食堂中间北路）新增「人才公寓新南门」站。
const campusBusRegularLoopStations = <CampusBusStation>[
  CampusBusStation(
    id: 'nuist-bus-stop-01',
    name: '行政楼南',
    first: CampusBusGeoPoint(longitude: 118.71905, latitude: 32.20571),
    second: CampusBusGeoPoint(longitude: 118.71915, latitude: 32.20579),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-02',
    name: '气象楼南',
    first: CampusBusGeoPoint(longitude: 118.717, latitude: 32.205),
    second: CampusBusGeoPoint(longitude: 118.7179, latitude: 32.205),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-03',
    name: '气象谷',
    first: CampusBusGeoPoint(longitude: 118.71347, latitude: 32.205),
    second: CampusBusGeoPoint(longitude: 118.71378, latitude: 32.20492),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-04',
    name: '中苑老食堂',
    first: CampusBusGeoPoint(longitude: 118.71127, latitude: 32.20473),
    second: CampusBusGeoPoint(longitude: 118.71076, latitude: 32.2046),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-05',
    name: '图书馆',
    first: CampusBusGeoPoint(longitude: 118.70806, latitude: 32.20422),
    second: CampusBusGeoPoint(longitude: 118.70846, latitude: 32.2042),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-06',
    name: '逸夫楼',
    first: CampusBusGeoPoint(longitude: 118.70627, latitude: 32.20368),
    second: CampusBusGeoPoint(longitude: 118.70606, latitude: 32.20346),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-07',
    name: '滨江楼',
    first: CampusBusGeoPoint(longitude: 118.70346, latitude: 32.20241),
    second: CampusBusGeoPoint(longitude: 118.70286, latitude: 32.202),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-08',
    name: '滨江食堂',
    first: CampusBusGeoPoint(longitude: 118.70164, latitude: 32.20568),
    second: CampusBusGeoPoint(longitude: 118.7013, latitude: 32.2058),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-09',
    name: '人才公寓南门',
    first: CampusBusGeoPoint(longitude: 118.70706, latitude: 32.20576),
    second: CampusBusGeoPoint(longitude: 118.70724, latitude: 32.20588),
  ),
  // 位于家属宿舍（118.70888..118.71027）与教职工食堂（118.71099..118.71143）之间的北路。
  CampusBusStation(
    id: 'nuist-bus-stop-14',
    name: '人才公寓新南门',
    first: CampusBusGeoPoint(longitude: 118.71055, latitude: 32.2062),
    second: CampusBusGeoPoint(longitude: 118.71068, latitude: 32.20628),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-10',
    name: '明德楼',
    first: CampusBusGeoPoint(longitude: 118.71321, latitude: 32.20652),
    second: CampusBusGeoPoint(longitude: 118.71356, latitude: 32.20664),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-11',
    name: '文德楼',
    first: CampusBusGeoPoint(longitude: 118.71579, latitude: 32.20683),
    second: CampusBusGeoPoint(longitude: 118.71563, latitude: 32.20692),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-12',
    name: '气象楼北',
    first: CampusBusGeoPoint(longitude: 118.7172, latitude: 32.20697),
    second: CampusBusGeoPoint(longitude: 118.71718, latitude: 32.20706),
  ),
  CampusBusStation(
    id: 'nuist-bus-stop-13',
    name: '行政楼北',
    first: CampusBusGeoPoint(longitude: 118.71913, latitude: 32.20718),
    second: CampusBusGeoPoint(longitude: 118.71893, latitude: 32.20726),
  ),
];

/// 高峰线新增的「风云剧场」双向站点（位于风云剧场东侧联络道，WGS84 坐标）。
const campusBusFengyunTheaterStation = CampusBusStation(
  id: 'nuist-bus-stop-15',
  name: '风云剧场',
  first: CampusBusGeoPoint(longitude: 118.71246, latitude: 32.20504),
  second: CampusBusGeoPoint(longitude: 118.71254, latitude: 32.20509),
);

/// 校园全部十五组双向站点（前 14 座为普通环线顺时针站点，末座为高峰线风云剧场站）。
const campusBusStations = <CampusBusStation>[
  ...campusBusRegularLoopStations,
  campusBusFengyunTheaterStation,
];

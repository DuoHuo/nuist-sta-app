'use strict';
// 地图与 Flutter 只交换当前页面的数据和地物编号，所有资源走同源环回代理。
const notify = value => window.CampusMap.postMessage(value);
const empty = {type:'FeatureCollection',features:[]};
let map, overview, previous = {}, markers = [];
window.startCampus = style => {
  if (map) return;
  try {
    map = new maplibregl.Map({container:'map',style,attributionControl:false,
      transformRequest(url) {
        if (new URL(url, location.href).origin !== location.origin) throw Error('非地图代理资源');
        return {url, credentials:'omit'};
      }});
    new ResizeObserver(()=>map.resize()).observe(document.querySelector('#map'));
    map.once('load',()=>{
      overview = {center:map.getCenter(),zoom:map.getZoom(),bearing:0,pitch:0};
      for(const name of ['features','buildings','rooms','street','route','passed'])
        map.addSource('nuist-'+name,{type:'geojson',data:empty});
      function layer(name,type,paint,geometry) {
        const source='nuist-'+name;
        map.addLayer({id:source+'-'+type,type,source,paint,
          ...(geometry?{filter:['==',['geometry-type'],geometry]}:{})});
      }
      layer('features','fill',{'fill-opacity':0.01},'Polygon');
      layer('features','line',{'line-opacity':0.01,'line-width':10},'LineString');
      layer('features','circle',{'circle-opacity':0.01,'circle-radius':8},'Point');
      layer('buildings','fill',{'fill-opacity':0.01},'Polygon');
      layer('buildings','fill-extrusion',{'fill-extrusion-color':'#b7cce1','fill-extrusion-height':['get','height_m'],'fill-extrusion-opacity':0.8},'Polygon');
      layer('rooms','fill',{'fill-color':'#afddff','fill-opacity':0.85,'fill-outline-color':'#32699a'},'Polygon');
      layer('street','line',{'line-color':'#16a6b6','line-width':4},'LineString');
      layer('street','circle',{'circle-color':'#16a6b6','circle-radius':6},'Point');
      layer('route','line',{'line-color':'#1674e6','line-width':6});
      layer('passed','line',{'line-color':'#8d9cab','line-width':6});
      map.on('click',event=>{
        for(const hit of map.queryRenderedFeatures(event.point)) {
          const p=hit.properties;
          if(hit.source==='nuist-rooms' && p.room_id!=null)return notify('room:'+p.room_id);
          if(hit.source==='nuist-street' && p.building_id!=null)return notify('street:'+p.building_id);
          if(hit.source==='nuist-buildings' && p.building_id!=null)return notify('place:'+p.building_id);
          if(hit.source==='nuist-features' && p.feature_id!=null)return notify('feature:'+p.feature_id);
        }
      });
      notify('ready');
    });
  } catch (_) {notify('error');}
};
window.updateCampus = s => {
  try {
    for(const key of ['features','buildings','rooms','street','route','passed'])
      if(key in s)map.getSource('nuist-'+key).setData(s[key]||empty);
    if(s.layer!==previous.layer || ('rooms' in s)){
      const city = s.layer==='city3d' && !('rooms' in s ? s.rooms : previous.rooms);
      map.setLayoutProperty('nuist-buildings-fill-extrusion','visibility',city?'visible':'none');
      map.setPitch(city?48:0);
    }
    if(s.building!==previous.building)map.setPaintProperty('nuist-buildings-fill','fill-opacity',
      ['case',['==',['to-string',['get','building_id']],s.building??''],0.25,0.01]);
    if(s.room!==previous.room)map.setPaintProperty('nuist-rooms-fill','fill-color',
      ['case',['==',['to-string',['get','room_id']],s.room??''],'#ffae55','#afddff']);
    for(const marker of markers)marker.remove();
    markers=[];
    function mark(item,kind){
      const el=document.createElement('div');el.className=kind;el.title=item.name;
      if(kind!=='stop')el.textContent=item.name;
      if(item.id)el.onclick=e=>{e.stopPropagation();notify('place:'+item.id);};
      markers.push(new maplibregl.Marker({element:el}).setLngLat(item.point).addTo(map));
    }
    s.stops.forEach(p=>mark(p,'stop'));s.buses.forEach(p=>mark(p,'pin bus'));s.pins.forEach(p=>mark(p,'pin'));
    if(s.center)markers.push(new maplibregl.Marker({color:'#df563a'}).setLngLat(s.center).addTo(map));
    if(s.user)markers.push(new maplibregl.Marker({color:'#1674e6'}).setLngLat(s.user).addTo(map));
    if(s.nav)map.easeTo({center:s.nav,bearing:s.bearing||0,pitch:45,zoom:18,offset:s.offset});
    else if(s.route && s.fit){
      const bounds=new maplibregl.LngLatBounds();
      function extend(obj){if(!obj)return;if(Array.isArray(obj)){if(typeof obj[0]==='number')bounds.extend(obj);else obj.forEach(extend);}else extend(obj.features||obj.geometry||obj.coordinates);}
      extend(s.route);if(!bounds.isEmpty())map.fitBounds(bounds,{padding:40,maxZoom:18,offset:s.offset});
    }else if(previous.reset!=null && s.reset!==previous.reset)map.easeTo(overview);
    else if(s.focus!==previous.focus && s.user && previous.focus!=null)map.easeTo({center:s.user,zoom:17});
    else if(s.center && s.selected!==previous.selected)map.easeTo({center:s.center,zoom:18,offset:s.offset});
    else if(previous.zoom!=null && previous.zoom!==s.zoom)map.zoomTo(map.getZoom()+s.zoom-previous.zoom);
    previous={...previous,...s};
  }catch(_){notify('error');}
};

(() => {
  const STYLES = {
    dark: "https://tiles.openfreemap.org/styles/dark",
    fiord: "https://tiles.openfreemap.org/styles/fiord",
    liberty: "https://tiles.openfreemap.org/styles/liberty",
  };

  const VALID_CATEGORIES = new Set(["craft_beer", "rock_club", "pub_bar", "other"]);

  let map = null;
  let styleReady = false;
  let dirtyData = false;
  let dirtySelection = false;
  let dirtyPickedCoord = false;
  let currentStyle = "dark";
  let currentMode = "browse";
  let lastGeoJson = { type: "FeatureCollection", features: [] };
  let lastSelectedId = "";
  let pickedCoord = null;
  let onSelectCb = null;
  let onErrorCb = null;
  let onPickCoordCb = null;
  let hoverPopup = null;
  let hoveredFeatureId = null;

  function prefersReducedMotion() {
    return (
      typeof window.matchMedia === "function" &&
      window.matchMedia("(prefers-reduced-motion: reduce)").matches
    );
  }

  function animDuration(ms) {
    return prefersReducedMotion() ? 0 : ms;
  }

  function isMobileLayout() {
    return (
      typeof window.matchMedia === "function" &&
      window.matchMedia("(max-width: 860px)").matches
    );
  }

  function safePadding(hasDetail) {
    const mapEl = document.getElementById("map-layer");
    const width = mapEl ? mapEl.clientWidth : window.innerWidth;
    const height = mapEl ? mapEl.clientHeight : window.innerHeight;
    const maxW = Math.max(0, Math.floor(width * 0.4));
    const maxH = Math.max(0, Math.floor(height * 0.4));

    if (isMobileLayout()) {
      const sidebar = document.querySelector(".sidebar");
      const detail = hasDetail ? document.querySelector(".detail-panel") : null;
      const topRaw = sidebar ? Math.ceil(sidebar.getBoundingClientRect().height) + 20 : 64;
      const bottomRaw = detail
        ? Math.ceil(detail.getBoundingClientRect().height) + 20
        : hasDetail
          ? 240
          : 48;
      return {
        top: Math.min(topRaw, maxH),
        bottom: Math.min(bottomRaw, maxH),
        left: Math.min(24, maxW),
        right: Math.min(24, maxW),
      };
    }

    const sidebar = document.querySelector(".sidebar");
    const detail = hasDetail ? document.querySelector(".detail-panel") : null;
    const leftRaw = sidebar ? Math.ceil(sidebar.getBoundingClientRect().width) + 28 : 396;
    const rightRaw = detail
      ? Math.ceil(detail.getBoundingClientRect().width) + 28
      : hasDetail
        ? 436
        : 56;
    return {
      top: Math.min(64, maxH),
      bottom: Math.min(56, maxH),
      left: Math.min(leftRaw, maxW),
      right: Math.min(rightRaw, maxW),
    };
  }

  function categoryColorExpr() {
    return [
      "match",
      ["get", "category"],
      "craft_beer",
      "#f59e0b",
      "rock_club",
      "#f43f5e",
      "pub_bar",
      "#14b8a6",
      "#94a3b8",
    ];
  }

  function categoryClass(cat) {
    return VALID_CATEGORIES.has(cat) ? cat : "other";
  }

  function categoryLabel(cat) {
    if (cat === "craft_beer") return "Craft Beer";
    if (cat === "rock_club") return "Rock Club";
    if (cat === "pub_bar") return "Pub & Bar";
    return "Place";
  }

  function escapeHtml(s) {
    return String(s || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function selectedFeatureCollection() {
    if (!lastSelectedId || !lastGeoJson || !Array.isArray(lastGeoJson.features)) {
      return { type: "FeatureCollection", features: [] };
    }
    const found = lastGeoJson.features.find(
      (f) => f.properties && f.properties.id === lastSelectedId
    );
    return {
      type: "FeatureCollection",
      features: found ? [found] : [],
    };
  }

  function pickedCoordCollection() {
    if (!pickedCoord || !Number.isFinite(pickedCoord.lng) || !Number.isFinite(pickedCoord.lat)) {
      return { type: "FeatureCollection", features: [] };
    }
    return {
      type: "FeatureCollection",
      features: [
        {
          type: "Feature",
          geometry: {
            type: "Point",
            coordinates: [pickedCoord.lng, pickedCoord.lat],
          },
          properties: {},
        },
      ],
    };
  }

  function clearHover() {
    hoveredFeatureId = null;
    if (hoverPopup) {
      hoverPopup.remove();
    }
    if (map) {
      map.getCanvas().style.cursor = currentMode === "pick_coord" ? "crosshair" : "";
    }
  }

  function installLayers() {
    if (!map) return false;

    if (!map.getSource("places")) {
      map.addSource("places", {
        type: "geojson",
        data: lastGeoJson,
        cluster: true,
        clusterMaxZoom: 11,
        clusterRadius: 42,
      });
    } else {
      map.getSource("places").setData(lastGeoJson);
    }

    if (!map.getSource("selected-place")) {
      map.addSource("selected-place", {
        type: "geojson",
        data: selectedFeatureCollection(),
      });
    } else {
      map.getSource("selected-place").setData(selectedFeatureCollection());
    }

    if (!map.getSource("picked-coord")) {
      map.addSource("picked-coord", {
        type: "geojson",
        data: pickedCoordCollection(),
      });
    } else {
      map.getSource("picked-coord").setData(pickedCoordCollection());
    }

    if (!map.getLayer("clusters")) {
      map.addLayer({
        id: "clusters",
        type: "circle",
        source: "places",
        filter: ["has", "point_count"],
        paint: {
          "circle-color": [
            "step",
            ["get", "point_count"],
            "#d97706",
            10,
            "#ea580c",
            40,
            "#e11d48",
          ],
          "circle-radius": [
            "step",
            ["get", "point_count"],
            17,
            10,
            22,
            40,
            27,
          ],
          "circle-stroke-width": 2,
          "circle-stroke-color": "rgba(15, 17, 23, 0.85)",
          "circle-opacity": 0.92,
        },
      });
    }

    if (!map.getLayer("cluster-count")) {
      map.addLayer({
        id: "cluster-count",
        type: "symbol",
        source: "places",
        filter: ["has", "point_count"],
        layout: {
          "text-field": ["get", "point_count_abbreviated"],
          "text-size": 12,
          // OpenFreeMap tiles serve Noto Sans glyphs (not Open Sans).
          "text-font": ["Noto Sans Bold"],
        },
        paint: {
          "text-color": "#ffffff",
        },
      });
    }

    if (!map.getLayer("unclustered-points")) {
      map.addLayer({
        id: "unclustered-points",
        type: "circle",
        source: "places",
        filter: ["!", ["has", "point_count"]],
        paint: {
          "circle-color": categoryColorExpr(),
          "circle-radius": [
            "interpolate",
            ["linear"],
            ["zoom"],
            3,
            5,
            10,
            7,
            15,
            9,
          ],
          "circle-stroke-width": 2,
          "circle-stroke-color": "#0b0d12",
          "circle-opacity": 0.94,
        },
      });
    }

    if (!map.getLayer("selected-halo")) {
      map.addLayer({
        id: "selected-halo",
        type: "circle",
        source: "selected-place",
        paint: {
          "circle-color": categoryColorExpr(),
          "circle-radius": 18,
          "circle-opacity": 0.28,
        },
      });
    }

    if (!map.getLayer("selected-point")) {
      map.addLayer({
        id: "selected-point",
        type: "circle",
        source: "selected-place",
        paint: {
          "circle-color": categoryColorExpr(),
          "circle-radius": 10,
          "circle-stroke-width": 3,
          "circle-stroke-color": "#ffffff",
        },
      });
    }

    if (!map.getLayer("picked-coord-halo")) {
      map.addLayer({
        id: "picked-coord-halo",
        type: "circle",
        source: "picked-coord",
        paint: {
          "circle-color": "#38bdf8",
          "circle-radius": 18,
          "circle-opacity": 0.3,
        },
      });
    }

    if (!map.getLayer("picked-coord-point")) {
      map.addLayer({
        id: "picked-coord-point",
        type: "circle",
        source: "picked-coord",
        paint: {
          "circle-color": "#38bdf8",
          "circle-radius": 8,
          "circle-stroke-width": 3,
          "circle-stroke-color": "#ffffff",
        },
      });
    }

    return true;
  }

  function hasAllLayers() {
    return (
      map &&
      !!map.getSource("places") &&
      !!map.getSource("selected-place") &&
      !!map.getSource("picked-coord") &&
      !!map.getLayer("clusters") &&
      !!map.getLayer("cluster-count") &&
      !!map.getLayer("unclustered-points") &&
      !!map.getLayer("selected-halo") &&
      !!map.getLayer("selected-point") &&
      !!map.getLayer("picked-coord-halo") &&
      !!map.getLayer("picked-coord-point")
    );
  }

  function existingInteractiveLayers(candidates) {
    if (!map) return [];
    return candidates.filter((id) => !!map.getLayer(id));
  }

  function showHoverPopup(feature) {
    if (!map || !feature || !feature.properties) return;
    const props = feature.properties;
    const fid = props.id || "";
    if (fid && fid === hoveredFeatureId && hoverPopup && hoverPopup.isOpen()) {
      return;
    }
    hoveredFeatureId = fid;
    const coords = feature.geometry.coordinates.slice();
    const loc = [props.city, props.country].filter(Boolean).join(", ");
    const catCls = categoryClass(props.category);
    const html = `
      <div class="map-tooltip">
        <div class="map-tooltip-name">${escapeHtml(props.name)}</div>
        <div class="map-tooltip-meta">
          <span class="dot dot-${catCls}"></span>
          <span>${escapeHtml(categoryLabel(props.category))}</span>
          ${loc ? `<span>· ${escapeHtml(loc)}</span>` : ""}
        </div>
      </div>
    `;
    if (!hoverPopup) {
      hoverPopup = new maplibregl.Popup({
        closeButton: false,
        closeOnClick: false,
        offset: 12,
        className: "pubs-popup",
      });
    }
    hoverPopup.setLngLat(coords).setHTML(html).addTo(map);
  }

  function bindInteractions() {
    // Single prioritized click handler prevents duplicate callbacks when
    // `selected-point` overlaps `unclustered-points`, and supports `pick_coord`.
    map.on("click", async (e) => {
      if (currentMode === "pick_coord") {
        if (onPickCoordCb && e.lngLat) {
          const wrapped = typeof e.lngLat.wrap === "function" ? e.lngLat.wrap() : e.lngLat;
          onPickCoordCb(wrapped.lng, wrapped.lat);
        }
        return;
      }

      const pointLayers = existingInteractiveLayers([
        "selected-point",
        "unclustered-points",
      ]);
      if (pointLayers.length > 0) {
        const pointHits = map.queryRenderedFeatures(e.point, {
          layers: pointLayers,
        });
        if (pointHits.length > 0) {
          const id = pointHits[0].properties && pointHits[0].properties.id;
          if (id && onSelectCb) {
            onSelectCb(id);
          }
          return;
        }
      }

      const clusterLayers = existingInteractiveLayers(["clusters"]);
      if (clusterLayers.length > 0) {
        const clusters = map.queryRenderedFeatures(e.point, {
          layers: clusterLayers,
        });
        if (clusters.length > 0) {
          const clusterId = clusters[0].properties.cluster_id;
          const source = map.getSource("places");
          try {
            const zoom = await source.getClusterExpansionZoom(clusterId);
            map.easeTo({
              center: clusters[0].geometry.coordinates,
              zoom: Math.min(zoom + 0.5, 16),
              padding: safePadding(!!lastSelectedId),
              duration: animDuration(450),
            });
          } catch (_err) {
            map.easeTo({
              center: clusters[0].geometry.coordinates,
              zoom: map.getZoom() + 2,
              padding: safePadding(!!lastSelectedId),
              duration: animDuration(400),
            });
          }
        }
      }
    });

    // Unified hover handler covers both `selected-point`, `unclustered-points`, and `clusters`.
    map.on("mousemove", (e) => {
      if (e.originalEvent && e.originalEvent.buttons !== 0) {
        return;
      }
      if (currentMode === "pick_coord") {
        map.getCanvas().style.cursor = "crosshair";
        return;
      }
      const pointLayers = existingInteractiveLayers([
        "selected-point",
        "unclustered-points",
      ]);
      if (pointLayers.length > 0) {
        const pointHits = map.queryRenderedFeatures(e.point, {
          layers: pointLayers,
        });
        if (pointHits.length > 0) {
          map.getCanvas().style.cursor = "pointer";
          showHoverPopup(pointHits[0]);
          return;
        }
      }
      const clusterLayers = existingInteractiveLayers(["clusters"]);
      if (clusterLayers.length > 0) {
        const clusterHits = map.queryRenderedFeatures(e.point, {
          layers: clusterLayers,
        });
        if (clusterHits.length > 0) {
          hoveredFeatureId = null;
          if (hoverPopup) hoverPopup.remove();
          map.getCanvas().style.cursor = "pointer";
          return;
        }
      }
      clearHover();
    });

    map.getCanvas().addEventListener("mouseleave", clearHover);
  }

  function reportError(msg) {
    if (typeof onErrorCb === "function") {
      onErrorCb(msg);
    }
  }

  window.__pubsMap = {
    init(opts) {
      if (typeof opts === "function") {
        onSelectCb = opts;
      } else if (opts && typeof opts === "object") {
        if (opts.initialStyle && STYLES[opts.initialStyle]) {
          currentStyle = opts.initialStyle;
        }
        onSelectCb = opts.onSelect || null;
        onErrorCb = opts.onError || null;
        onPickCoordCb = opts.onPickCoord || null;
      }
      if (map) return;

      const container = document.getElementById("map-layer");
      if (!container) {
        reportError("Map container element not found.");
        return;
      }
      if (typeof maplibregl === "undefined") {
        reportError("MapLibre GL JS failed to load. Check your network connection.");
        return;
      }

      try {
        map = new maplibregl.Map({
          container,
          style: STYLES[currentStyle],
          center: [12.0, 44.0],
          zoom: 2.6,
          attributionControl: false,
        });
      } catch (err) {
        const detail = err && err.message ? ` (${err.message})` : "";
        reportError(`Unable to initialize WebGL map${detail}.`);
        return;
      }

      map.addControl(
        new maplibregl.AttributionControl({ compact: isMobileLayout() }),
        "bottom-right"
      );
      map.addControl(
        new maplibregl.NavigationControl({ showCompass: false }),
        "bottom-left"
      );

      let reportedTileError = false;
      map.on("error", (ev) => {
        const status = ev && ev.error && ev.error.status;
        const msg = ev && ev.error && ev.error.message ? ev.error.message : "";
        // Ignore expected AbortError cancellations during fast pan/style switches
        if (msg.includes("AbortError") || msg.includes("aborted")) return;
        if (!reportedTileError && (status >= 400 || msg.includes("Failed to fetch") || msg.includes("WebGL"))) {
          reportedTileError = true;
          reportError("Map tiles failed to load. Switching map style or checking network may help.");
        }
      });

      const ensureLayers = () => {
        if (!map) return;
        try {
          if (!hasAllLayers()) {
            const ok = installLayers();
            if (ok && hasAllLayers()) {
              styleReady = true;
              dirtyData = false;
              dirtySelection = false;
              dirtyPickedCoord = false;
            }
          } else {
            styleReady = true;
            if (dirtyData) {
              map.getSource("places").setData(lastGeoJson);
              map.getSource("selected-place").setData(selectedFeatureCollection());
              dirtyData = false;
              dirtySelection = false;
            } else if (dirtySelection) {
              map.getSource("selected-place").setData(selectedFeatureCollection());
              dirtySelection = false;
            }
            if (dirtyPickedCoord && map.getSource("picked-coord")) {
              map.getSource("picked-coord").setData(pickedCoordCollection());
              dirtyPickedCoord = false;
            }
          }
        } catch (_err) {
          // Style is still mid-transition; wait for next style.load / styledata / idle.
          styleReady = false;
        }
      };

      map.on("load", ensureLayers);
      map.on("style.load", () => {
        reportedTileError = false;
        ensureLayers();
      });
      map.on("styledata", ensureLayers);
      map.on("idle", ensureLayers);

      bindInteractions();
    },

    updatePlaces(geojsonStr, selectedId) {
      try {
        lastGeoJson = JSON.parse(geojsonStr);
      } catch (_err) {
        lastGeoJson = { type: "FeatureCollection", features: [] };
      }
      lastSelectedId = selectedId || "";
      dirtyData = true;
      dirtySelection = true;
      clearHover();
      if (map && styleReady) {
        try {
          installLayers();
          dirtyData = false;
          dirtySelection = false;
        } catch (_err) {
          styleReady = false;
        }
      }
    },

    setSelected(selectedId) {
      lastSelectedId = selectedId || "";
      dirtySelection = true;
      if (map && styleReady && map.getSource("selected-place")) {
        map.getSource("selected-place").setData(selectedFeatureCollection());
        dirtySelection = false;
      }
    },

    flyTo(lng, lat, zoom, hasDetail) {
      if (!map) return;
      map.easeTo({
        center: [lng, lat],
        zoom: Math.max(map.getZoom(), zoom || 13),
        padding: safePadding(!!hasDetail),
        duration: animDuration(650),
      });
    },

    fitBounds(minLng, minLat, maxLng, maxLat, hasDetail) {
      if (!map) return;
      const span = Math.max(Math.abs(maxLng - minLng), Math.abs(maxLat - minLat));
      if (span < 0.002) {
        map.easeTo({
          center: [(minLng + maxLng) / 2, (minLat + maxLat) / 2],
          zoom: 14,
          padding: safePadding(!!hasDetail),
          duration: animDuration(650),
        });
        return;
      }
      try {
        map.fitBounds(
          [
            [minLng, minLat],
            [maxLng, maxLat],
          ],
          {
            padding: safePadding(!!hasDetail),
            maxZoom: 14.5,
            duration: animDuration(650),
          }
        );
      } catch (_err) {
        map.easeTo({
          center: [(minLng + maxLng) / 2, (minLat + maxLat) / 2],
          zoom: 5,
          duration: animDuration(650),
        });
      }
    },

    resetView(hasDetail) {
      if (!map) return;
      map.easeTo({
        center: [12.0, 40.0],
        zoom: 2.3,
        padding: safePadding(!!hasDetail),
        duration: animDuration(650),
      });
    },

    setStyle(styleKey) {
      const next = STYLES[styleKey] ? styleKey : "dark";
      if (!map) {
        currentStyle = next;
        return;
      }
      if (next === currentStyle && styleReady) return;
      currentStyle = next;
      styleReady = false;
      dirtyData = true;
      dirtySelection = true;
      clearHover();
      map.setStyle(STYLES[next], { diff: false });
    },

    setMode(mode) {
      currentMode = mode === "pick_coord" ? "pick_coord" : "browse";
      clearHover();
      if (document && document.body) {
        document.body.classList.toggle("pick-coord-mode", currentMode === "pick_coord");
      }
      if (map) {
        map.getCanvas().style.cursor = currentMode === "pick_coord" ? "crosshair" : "";
      }
    },

    setPickedCoord(lng, lat) {
      pickedCoord = { lng, lat };
      dirtyPickedCoord = true;
      if (map && styleReady && map.getSource("picked-coord")) {
        map.getSource("picked-coord").setData(pickedCoordCollection());
        dirtyPickedCoord = false;
      }
    },

    clearPickedCoord() {
      pickedCoord = null;
      dirtyPickedCoord = true;
      if (map && styleReady && map.getSource("picked-coord")) {
        map.getSource("picked-coord").setData(pickedCoordCollection());
        dirtyPickedCoord = false;
      }
    },

    destroy() {
      clearHover();
      if (document && document.body) {
        document.body.classList.remove("pick-coord-mode");
      }
      if (map) {
        map.remove();
        map = null;
      }
      styleReady = false;
      dirtyData = false;
      dirtySelection = false;
      dirtyPickedCoord = false;
      lastGeoJson = { type: "FeatureCollection", features: [] };
      lastSelectedId = "";
      pickedCoord = null;
      onSelectCb = null;
      onErrorCb = null;
      onPickCoordCb = null;
    },
  };
})();

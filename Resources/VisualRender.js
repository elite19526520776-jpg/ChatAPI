// Loaded as the body of WKWebView.callAsyncJavaScript in a private content world.
// Model strings are data. Never execute a chart callback or a page script.
"use strict";
const root = document.getElementById("stage");
let content = root;
const w = Math.max(80, Math.floor(width));
const ink = dark ? "#f2f4f7" : "#172333";
const muted = dark ? "#b3bfca" : "#516272";
const colors = ["#079a96", "#507ce4", "#e98a37", "#9c70cd", "#d34e77", "#5ba665", "#37a5d6"];
root.style.cssText = "width:" + w + "px;color:" + ink + ";font-size:" + fontSize + "px";
document.documentElement.style.colorScheme = dark ? "dark" : "light";
if (full) root.style.padding = "12px";
const space = w - (full ? 24 : 0);
const fail = () => { throw new Error("Cannot display block"); };
function sanitize(markup, svg = false, styles = false) {
    const fragment = DOMPurify.sanitize(markup, {
        USE_PROFILES: svg ? {svg:true,svgFilters:true} : {html:true,svg:true,svgFilters:true,mathMl:true},
        FORBID_TAGS:["script","object","embed","iframe","frame","base","link","meta","form","input","button","textarea",
            "audio","video","source","foreignObject","foreignobject","animate","set","animateMotion","animateTransform",
            "discard","feImage"].concat(styles ? [] : ["style"]),
        FORBID_ATTR:["srcset","action","formaction","target","autofocus","ping","download","poster","srcdoc"],
        RETURN_DOM_FRAGMENT:true
    });
    for (const el of fragment.querySelectorAll("*")) {
        for (const key of ["src","href","xlink:href"]) {
            const v = el.getAttribute(key);
            if (v && !v.startsWith("#") && !/^data:image\/(png|jpeg|gif|webp);base64,/i.test(v)) el.removeAttribute(key);
        }
        if (el.localName === "a") el.removeAttribute("href");
    }
    return fragment;
}
function diagram(markup) {
    const host = root.attachShadow({mode:"closed"});
    content = host;
    host.append(sanitize(markup,true,true));
    const svg = host.querySelector("svg");
    if (!svg) fail();
    const vb = svg.viewBox.baseVal;
    if (!vb.width || !vb.height) {
        const b = svg.getBBox();
        const length = attr => {
            const value = svg.getAttribute(attr) || "";
            return /^\d+(?:\.\d+)?(?:px)?$/.test(value) ? parseFloat(value) : 0;
        };
        const sw = length("width");
        const sh = length("height");
        if (sw && sh) svg.setAttribute("viewBox","0 0 " + sw + " " + sh);
        else if (b.width > 0 && b.height > 0) {
            svg.setAttribute("viewBox",[b.x-3,b.y-3,b.width+6,b.height+6].join(" "));
        } else fail();
    }
    if (!(vb.width > 0 && vb.height > 0)) fail();
    const natural = full ? Math.max(space, Math.min(vb.width, 2800)) : space;
    const width = Math.min(natural, (full ? 6000 : 495) * vb.width / vb.height);
    svg.style.cssText += ";display:block;max-width:none;margin:auto;width:" + width + "px;height:" +
        Math.ceil(width * vb.height / vb.width) + "px";
}
function validate(object) {
    const visit = [object];
    let count = 0;
    while (visit.length) {
        const value = visit.pop();
        if (++count > 48000) fail();
        if (typeof value === "string" && /^(?:image:\/\/|https?:|javascript:|data:)/i.test(value)) fail();
        if (!value || typeof value !== "object") continue;
        for (const key of Object.keys(value)) {
            if (["__proto__","prototype","constructor","datasetIndexKey","pluginsCode","backgroundImage"].includes(key)) fail();
            visit.push(value[key]);
        }
    }
}
function chart(config) {
    validate(config);
    if (!config || typeof config !== "object" || Array.isArray(config)) fail();
    const title = Array.isArray(config.title) ? config.title[0] : config.title;
    const head = typeof title === "string" ? title : title?.text;
    if (head && title.show !== false) {
        const line = document.createElement("div");
        line.textContent = [head,title.subtext].filter(Boolean).join(" · ");
        line.style.cssText = "font-weight:600;font-size:16px;padding-bottom:5px";
        root.append(line);
    }
    delete config.title;
    const chartWidth = full ? Math.max(570,space) : space;
    const box = document.createElement("div");
    box.style.cssText = "position:relative;width:" + chartWidth + "px;height:" + (full ? 440 : 320) + "px";
    root.append(box);
    if (config.series) {
        if (!globalThis.echarts) fail();
        const series = Array.isArray(config.series) ? config.series : [config.series];
        if (!series.length || series.length > 100) fail();
        config.backgroundColor = "transparent";
        config.animation = false;
        config.stateAnimation = {duration:0};
        config.textStyle ??= {};
        config.color ??= colors;
        config.textStyle = {...config.textStyle, color:ink, fontFamily:"-apple-system, sans-serif"};
        const legend = !!config.legend || series.length > 1 && series.some(s => s.name);
        if (legend && !Array.isArray(config.legend)) {
            config.legend = {...config.legend, type:"scroll",orient:"horizontal",left:"center",top:0,bottom:"auto",
                textStyle:{color:muted,fontSize:12},pageTextStyle:{color:ink}};
        }
        if (config.xAxis && config.yAxis && !Array.isArray(config.grid)) {
            config.grid = {left:8,right:14,top:legend ? 54 : 32,bottom:config.dataZoom ? 46 : 10,
                ...config.grid,containLabel:true};
        }
        for (const key of ["xAxis","yAxis"]) {
            for (const axis of [config[key]].flat().filter(Boolean)) {
                axis.axisLabel = {color:muted,hideOverlap:true,...axis.axisLabel};
                if (!full && axis.type === "category") {
                    axis.axisLabel.width ??= key === "xAxis" ? 65 : 90;
                    axis.axisLabel.overflow ??= "truncate";
                }
            }
        }
        for (const s of series) {
            if (s.type === "pie" && !full && series.length === 1) {
                s.radius ??= "54%";
                s.label = {...s.label,width:64,overflow:"truncate",color:ink};
                s.avoidLabelOverlap = true;
            }
        }
        config.tooltip = {trigger:config.xAxis ? "axis" : "item",renderMode:"richText",confine:true,show:full};
        delete config.toolbox;
        echarts.init(box,dark ? "dark" : null,{renderer:"svg"}).setOption(config);
        if (!box.querySelector("svg path, svg rect, svg circle, svg polygon, svg polyline")) fail();
    } else {
        // Compact chart JSON as well as complete Chart.js configuration.
        if (Array.isArray(config.labels) && !config.data?.datasets) {
            const values = config.values ?? config.data;
            if (!config.datasets && (!Array.isArray(values) || values.length !== config.labels.length)) fail();
            config.data = {labels:config.labels,datasets:config.datasets ??
                [{label:config.label ?? "",data:values}]};
        }
        if (config.type === "donut") config.type = "doughnut";
        if (!globalThis.Chart || !config.type || !Array.isArray(config.data?.datasets) ||
            !config.data.datasets.length || config.data.datasets.length > 100) fail();
        const canvas = document.createElement("canvas");
        canvas.width = chartWidth;
        canvas.height = full ? 440 : 320;
        box.append(canvas);
        config.options = {...config.options,animation:false,responsive:false,maintainAspectRatio:false,color:ink};
        const categorical = ["pie","doughnut","polarArea"].includes(config.type);
        const plugins = config.options.plugins ?? {};
        const legend = plugins.legend === false ? {display:false} : plugins.legend;
        const single = config.data.datasets.length === 1 && !config.data.datasets[0].label;
        config.options.plugins = {...plugins,
            legend:{position:"bottom",display:categorical || !single,...legend,
                labels:{boxWidth:12,color:muted,...legend?.labels}},
            tooltip:{...plugins.tooltip,enabled:full}
        };
        config.options.devicePixelRatio = Math.min(3,window.devicePixelRatio || 2);
        for (const [i,series] of config.data.datasets.entries()) {
            series.borderColor ??= categorical ? (dark ? "#1c1c1e" : "#fff") : colors[i%colors.length];
            series.backgroundColor ??= categorical ? colors : colors[i%colors.length] + "b6";
        }
        delete config.plugins;
        Chart.defaults.color = muted;
        Chart.defaults.borderColor = dark ? "#ffffff22" : "#0000001a";
        new Chart(canvas,config);
    }
}
function math() {
    const style = document.createElement("style");
    style.textContent = css;
    document.head.append(style);
    const options = {trust:false,maxExpand:800,maxSize:12,throwOnError:true,strict:"ignore"};
    if (kind === "latex") {
        let expression = source.trim();
        for (const [a,b] of [["$$","$$"],["\\[","\\]"],["\\(","\\)"],["$","$"]]) {
            if (expression.startsWith(a) && expression.endsWith(b)) {
                expression = expression.slice(a.length,-b.length);
                break;
            }
        }
        katex.render(expression,root,{...options,displayMode:true});
    } else {
        const parts = [];
        const token = "FORMULA" + Math.random().toString(36).slice(2) + "X";
        const pieces = /(\x60[^\x60]*\x60)|\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\(([\s\S]+?)\\\)|(?<!\\)\$(?![\s$])([^$\n]+?)(?<!\s)\$(?![0-9])|(\\begin\{(?:equation|align|gather|matrix|cases)\*?\}[\s\S]+?\\end\{[a-z]+\*?\})/g;
        const template = source.replace(pieces,(all,code,dd,br,par,one,env) => {
            if (code) return code;
            parts.push({expression:dd ?? br ?? par ?? one ?? env,display:!!(dd || br || env),raw:all});
            return token + (parts.length - 1) + "Z";
        });
        root.append(sanitize(marked.parse(template,{gfm:true,breaks:true,async:false})));
        const walker = document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
        const nodes = [];
        while (walker.nextNode()) if (walker.currentNode.data.includes(token)) nodes.push(walker.currentNode);
        const marker = new RegExp(token+"(\\d+)Z","g");
        for (const node of nodes) {
            const frag = document.createDocumentFragment();
            let from = 0;
            for (const hit of node.data.matchAll(marker)) {
                frag.append(node.data.slice(from,hit.index));
                const part = parts[Number(hit[1])];
                const span = document.createElement("span");
                try { katex.render(part.expression,span,{...options,displayMode:part.display}); }
                catch { span.textContent = part.raw; }
                frag.append(span);
                from = hit.index + hit[0].length;
            }
            frag.append(node.data.slice(from));
            node.replaceWith(frag);
        }
    }
}
if (kind === "mermaid") {
    if (/%%\s*\{|^\s*---|^\s*click\s/im.test(source)) fail();
    mermaid.initialize({startOnLoad:false,theme:dark ? "dark" : "default",securityLevel:"strict",htmlLabels:false,
        flowchart:{htmlLabels:false},fontFamily:"-apple-system, sans-serif",maxEdges:450,maxTextSize:65000});
    const result = await mermaid.render("chartDiagram",source);
    diagram(result.svg);
} else if (kind === "svg") {
    diagram(source);
} else if (kind === "html") {
    const host = root.attachShadow({mode:"closed"});
    content = host;
    const markup = new DOMParser().parseFromString(source,"text/html");
    for (const style of markup.head.querySelectorAll("style")) {
        const sheet = document.createElement("style");
        sheet.textContent = style.textContent.replace(/:host|::slotted/ig,".unavailable");
        host.append(sheet);
    }
    const container = document.createElement("div");
    container.append(sanitize(markup.body.innerHTML,false,false));
    if (container.querySelector("canvas") || (!container.textContent.trim() && !container.querySelector("svg,img[src],table"))) fail();
    host.append(container);
} else if (kind === "echarts" || kind === "chart") {
    chart(JSON.parse(source));
} else {
    math();
}
// Force style resolution before waiting for newly inserted math fonts.
void root.offsetHeight;
await Promise.all([document.fonts.ready,...Array.from(content.querySelectorAll("img[src]")).map(i=>i.decode().catch(()=>{}))]);
if (!full && root.scrollWidth > w + 2) {
    const ratio = w / root.scrollWidth;
    root.style.transformOrigin = "top left";
    root.style.transform = "scale(" + ratio + ")";
}
const measured = root.getBoundingClientRect().height;
if (!Number.isFinite(measured) || measured <= 0 || measured > 16000) fail();
return Math.ceil(measured);

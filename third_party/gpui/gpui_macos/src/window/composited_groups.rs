use super::{
    frame_drawable::{Acquisition, IMMEDIATE_DRAWABLE_WAIT},
    layer_mesh,
    layout_writes::{self, Writer},
    liquid_glass::{transparent_class, with_disabled_actions},
};
use gpui::{Bounds, CompositedGroup, DevicePixels, LayerMesh, ScaledPixels, Scene, Size};
use gpui_apple::metal_renderer::DrawablesInUse;
use objc2::{
    class, msg_send,
    rc::Retained,
    runtime::{AnyClass, Bool, ProtocolObject},
};
use objc2_app_kit::{NSView, NSWindowOrderingMode};
use objc2_foundation::{NSPoint, NSRect, NSSize};
use objc2_metal::{MTLPixelFormat, MTLTexture};
use objc2_quartz_core::{CAMetalDrawable, CAMetalLayer};
use std::sync::OnceLock;

const COMPOSITED_DRAWABLES: usize = 3;

fn container_class() -> &'static AnyClass {
    static CLASS: OnceLock<&'static AnyClass> = OnceLock::new();
    CLASS.get_or_init(|| transparent_class(c"GPUICompositedGroupView", class!(NSView)))
}

fn content_class() -> &'static AnyClass {
    static CLASS: OnceLock<&'static AnyClass> = OnceLock::new();
    CLASS.get_or_init(|| transparent_class(c"GPUICompositedContentView", class!(NSView)))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) struct PixelRect {
    pub(super) x: u32,
    pub(super) y: u32,
    pub(super) width: u32,
    pub(super) height: u32,
}

impl PixelRect {
    pub(super) fn covering(
        bounds: Bounds<ScaledPixels>,
        window: Size<DevicePixels>,
    ) -> Option<Self> {
        let left = bounds.left().0.floor().max(0.);
        let top = bounds.top().0.floor().max(0.);
        let right = bounds.right().0.ceil().min(window.width.0 as f32);
        let bottom = bounds.bottom().0.ceil().min(window.height.0 as f32);
        (right.is_finite() && bottom.is_finite() && right > left && bottom > top).then_some(Self {
            x: left as u32,
            y: top as u32,
            width: (right - left) as u32,
            height: (bottom - top) as u32,
        })
    }

    pub(super) fn frame_in_host(self, scale_factor: f64, gpui_frame: [f64; 4]) -> [f64; 4] {
        let [gpui_x, gpui_y, _, _] = gpui_frame;
        let [x, y, width, height] = self.frame_in_gpui_view(scale_factor, gpui_frame[3]);
        [gpui_x + x, gpui_y + y, width, height]
    }

    pub(super) fn frame_in_gpui_view(self, scale_factor: f64, gpui_height: f64) -> [f64; 4] {
        let points = |pixels: u32| f64::from(pixels) / scale_factor;
        [
            points(self.x),
            gpui_height - points(self.y) - points(self.height),
            points(self.width),
            points(self.height),
        ]
    }
}

#[derive(Clone, Debug, PartialEq)]
pub(super) struct PreparedGroup {
    pub(super) group: CompositedGroup,
    pub(super) pixels: PixelRect,
}

pub(super) struct Prepared {
    pub(super) groups: Vec<PreparedGroup>,
    pub(super) targets: Vec<gpui_apple::metal_renderer::CompositedTarget>,
}

impl Prepared {
    pub(super) fn none() -> Self {
        Self {
            groups: Vec::new(),
            targets: Vec::new(),
        }
    }
}

pub(super) struct GroupLayer {
    group: PreparedGroup,
    layer: Retained<CAMetalLayer>,
    in_use: DrawablesInUse,
    acquisition: Acquisition,
}

#[derive(Clone, Debug, PartialEq)]
pub(super) struct ContainerWarp {
    pub(super) clip_radius: f64,
    pub(super) mesh: LayerMesh,
}

#[derive(Clone, Debug, PartialEq)]
pub(super) struct ContainerPlacement {
    pub(super) key: u64,
    pub(super) frame: [f64; 4],
    pub(super) content_frame: [f64; 4],
    pub(super) effect_origin: [f64; 2],
    pub(super) alpha: f64,
    pub(super) warp: Option<ContainerWarp>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub(super) struct CompositedLayout {
    pub(super) containers: Vec<ContainerPlacement>,
    pub(super) planned_after: u64,
}

impl CompositedLayout {
    pub(super) fn new(
        groups: &[PreparedGroup],
        scale_factor: f64,
        gpui_frame: [f64; 4],
        planned_after: u64,
        to_host: impl Fn([f64; 4]) -> [f64; 4],
    ) -> Self {
        Self {
            planned_after,
            containers: groups
                .iter()
                .map(|prepared| {
                    let [x, y, _, _] = prepared.pixels.frame_in_host(scale_factor, gpui_frame);
                    let frame = to_host(
                        prepared
                            .pixels
                            .frame_in_gpui_view(scale_factor, gpui_frame[3]),
                    );
                    let warp = prepared.group.warp.as_ref().map(|warp| ContainerWarp {
                        clip_radius: f64::from(warp.clip_radius).max(0.),
                        mesh: warp.mesh.clone(),
                    });
                    ContainerPlacement {
                        key: prepared.group.key,
                        frame,
                        content_frame: [0., 0., frame[2], frame[3]],
                        effect_origin: [x, y],
                        alpha: f64::from(prepared.group.alpha).clamp(0., 1.),
                        warp,
                    }
                })
                .collect(),
        }
    }

    pub(super) fn is_empty(&self) -> bool {
        self.containers.is_empty()
    }

    pub(super) fn container(&self, key: u64) -> Option<&ContainerPlacement> {
        self.containers
            .iter()
            .find(|container| container.key == key)
    }
}

struct CompositedLayer {
    key: u64,
    container: Retained<NSView>,
    content: Retained<NSView>,
    layer: Retained<CAMetalLayer>,
    in_use: DrawablesInUse,
    acquisition: Acquisition,
    applied: Option<ContainerPlacement>,
    placed_parent: *const NSView,
    prepared: u64,
}

impl CompositedLayer {
    fn new(key: u64, like: &CAMetalLayer) -> Self {
        let zero = NSRect::new(NSPoint::new(0., 0.), NSSize::new(0., 0.));
        let layer = CAMetalLayer::new();
        layer.setDevice(like.device().as_deref());
        layer.setPixelFormat(like.pixelFormat());
        layer.setColorspace(like.colorspace().as_deref());
        layer.setWantsExtendedDynamicRangeContent(like.wantsExtendedDynamicRangeContent());
        layer.setFramebufferOnly(like.framebufferOnly());
        layer.setOpaque(false);
        layer.setMaximumDrawableCount(COMPOSITED_DRAWABLES);
        layer.setAllowsNextDrawableTimeout(true);
        layer.setPresentsWithTransaction(true);
        let content: Retained<NSView> =
            unsafe { msg_send![msg_send![content_class(), alloc], initWithFrame: zero] };
        unsafe {
            let _: () = msg_send![&*content, setLayer: &*layer];
        }
        content.setWantsLayer(true);
        let container: Retained<NSView> =
            unsafe { msg_send![msg_send![container_class(), alloc], initWithFrame: zero] };
        container.setWantsLayer(true);
        unsafe {
            let backing: Option<Retained<objc2::runtime::AnyObject>> =
                msg_send![&*container, layer];
            if let Some(backing) = backing {
                let _: () = msg_send![&*backing, setAllowsGroupOpacity: Bool::YES];
            }
        }
        container.addSubview(&content);
        Self {
            key,
            container,
            content,
            layer,
            in_use: DrawablesInUse::default(),
            acquisition: Acquisition::default(),
            applied: None,
            placed_parent: std::ptr::null(),
            prepared: 0,
        }
    }

    fn place(
        &mut self,
        placement: &ContainerPlacement,
        host: &NSView,
        gpui_view: &NSView,
        compiled_mesh: Option<&layer_mesh::CompiledMesh>,
    ) {
        if !std::ptr::eq(self.placed_parent, host) {
            self.placed_parent = host;
            host.addSubview_positioned_relativeTo(
                &self.container,
                NSWindowOrderingMode::Above,
                Some(gpui_view),
            );
        }
        if self.applied.as_ref() == Some(placement) {
            return;
        }
        let [x, y, width, height] = placement.frame;
        let container_frame = NSRect::new(NSPoint::new(x, y), NSSize::new(width, height));
        if self.container.frame() != container_frame {
            layout_writes::record_in_view(Writer::VisualEffect, &self.container);
            self.container.setFrame(container_frame);
        }
        let [cx, cy, cw, ch] = placement.content_frame;
        let content_frame = NSRect::new(NSPoint::new(cx, cy), NSSize::new(cw, ch));
        if self.content.frame() != content_frame {
            layout_writes::record_in_view(Writer::VisualEffect, &self.container);
            self.content.setFrame(content_frame);
        }
        if self.container.alphaValue() != placement.alpha {
            self.container.setAlphaValue(placement.alpha);
        }
        let backing: Option<Retained<objc2::runtime::AnyObject>> =
            unsafe { msg_send![&*self.container, layer] };
        if let Some(backing) = backing {
            with_disabled_actions(|| match (&placement.warp, compiled_mesh) {
                (Some(warp), Some(compiled)) => {
                    unsafe {
                        let _: () = msg_send![&*backing, setMasksToBounds: Bool::YES];
                        let _: () = msg_send![&*backing, setCornerRadius: warp.clip_radius];
                    }
                    layer_mesh::apply_compiled(&backing, compiled);
                }
                _ => {
                    layer_mesh::clear(&backing);
                    unsafe {
                        let _: () = msg_send![&*backing, setMasksToBounds: Bool::NO];
                        let _: () = msg_send![&*backing, setCornerRadius: 0.0f64];
                    }
                }
            });
        }
        self.applied = Some(placement.clone());
    }

    fn remove(self) {
        self.container.removeFromSuperview();
    }

    fn withdraw(&mut self) {
        if unsafe { self.container.superview() }.is_some() {
            self.container.removeFromSuperview();
        }
        self.placed_parent = std::ptr::null();
        self.applied = None;
    }
}

pub(super) struct Container<'a> {
    pub(super) key: u64,
    pub(super) view: &'a NSView,
    pub(super) content: &'a NSView,
}

#[derive(Default)]
pub(super) struct CompositedHost {
    layers: Vec<CompositedLayer>,
    preparations: u64,
    shown: u64,
    torn_down: u64,
}

impl CompositedHost {
    pub(super) fn is_idle(&self) -> bool {
        self.layers.is_empty()
    }

    pub(super) fn keys(&self) -> Vec<u64> {
        self.layers.iter().map(|layer| layer.key).collect()
    }

    pub(super) fn placed_keys(&self) -> Vec<u64> {
        self.layers
            .iter()
            .filter(|layer| layer.applied.is_some())
            .map(|layer| layer.key)
            .collect()
    }

    pub(super) fn preparations(&self) -> u64 {
        self.preparations
    }

    pub(super) fn shown(&self) -> u64 {
        self.shown
    }

    pub(super) fn torn_down(&self) -> u64 {
        self.torn_down
    }

    pub(super) fn layers_for(
        &mut self,
        groups: &[CompositedGroup],
        like: &CAMetalLayer,
        scale_factor: f64,
        window: Size<DevicePixels>,
    ) -> Vec<GroupLayer> {
        self.preparations += 1;
        let preparation = self.preparations;
        groups
            .iter()
            .filter_map(|group| {
                let pixels = PixelRect::covering(group.bounds, window)?;
                let index = match self.layers.iter().position(|layer| layer.key == group.key) {
                    Some(index) => index,
                    None => {
                        self.layers.push(CompositedLayer::new(group.key, like));
                        self.layers.len() - 1
                    }
                };
                self.layers[index].prepared = preparation;
                let layer = &self.layers[index].layer;
                if layer.pixelFormat() != like.pixelFormat() {
                    layer.setPixelFormat(like.pixelFormat());
                    layer.setColorspace(like.colorspace().as_deref());
                }
                let in_use = self.layers[index].in_use.clone();
                let size = NSSize::new(f64::from(pixels.width), f64::from(pixels.height));
                if layer.drawableSize() != size {
                    layer.setDrawableSize(size);
                }
                if layer.contentsScale() != scale_factor {
                    layer.setContentsScale(scale_factor);
                }
                Some(GroupLayer {
                    group: PreparedGroup {
                        group: group.clone(),
                        pixels,
                    },
                    layer: layer.clone(),
                    acquisition: self.layers[index].acquisition.clone(),
                    in_use,
                })
            })
            .collect()
    }

    pub(super) fn placed_views(&self, layout: &CompositedLayout) -> Vec<(u64, *const NSView)> {
        layout
            .containers
            .iter()
            .filter_map(|placement| self.layers.iter().find(|layer| layer.key == placement.key))
            .filter(|layer| layer.applied.is_some())
            .map(|layer| (layer.key, Retained::as_ptr(&layer.container)))
            .collect()
    }

    pub(super) fn place(
        &mut self,
        layout: &CompositedLayout,
        host: &NSView,
        gpui_view: &NSView,
        compiled_meshes: &[(u64, layer_mesh::CompiledMesh)],
    ) -> Vec<Container<'_>> {
        for layer in &mut self.layers {
            if let Some(placement) = layout.container(layer.key) {
                if layer.applied.is_none() {
                    self.shown += 1;
                }
                let compiled = compiled_meshes
                    .iter()
                    .find(|(key, _)| *key == layer.key)
                    .map(|(_, mesh)| mesh);
                layer.place(placement, host, gpui_view, compiled);
            }
        }
        self.layers
            .iter()
            .filter(|layer| layout.container(layer.key).is_some())
            .map(|layer| Container {
                key: layer.key,
                view: &layer.container,
                content: &layer.content,
            })
            .collect()
    }

    pub(super) fn retire_unplaced(&mut self, layout: &CompositedLayout) {
        let mut index = 0;
        while index < self.layers.len() {
            let layer = &mut self.layers[index];
            if layout.container(layer.key).is_some() {
                index += 1;
            } else if layer.prepared > layout.planned_after {
                layer.withdraw();
                index += 1;
            } else {
                self.layers.remove(index).remove();
                self.torn_down += 1;
            }
        }
    }

    pub(super) fn remove(self) {
        for layer in self.layers {
            layer.remove();
        }
    }
}

fn drawable_fits(
    texture: &ProtocolObject<dyn MTLTexture>,
    pixels: PixelRect,
    format: MTLPixelFormat,
) -> bool {
    texture.width() == pixels.width as usize
        && texture.height() == pixels.height as usize
        && texture.pixelFormat() == format
}

pub(super) fn missing_warped_group(
    scene: &Scene,
    prepared: &Prepared,
    window: Size<DevicePixels>,
) -> bool {
    !scene.groups.is_empty()
        && scene.composited_groups().iter().any(|group| {
            group.warp.is_some()
                && PixelRect::covering(group.bounds, window).is_some()
                && !prepared
                    .groups
                    .iter()
                    .any(|ready| ready.group.key == group.key)
        })
}

pub(super) fn compile_warps(
    groups: &[PreparedGroup],
) -> Result<Vec<(u64, layer_mesh::CompiledMesh)>, &'static str> {
    groups
        .iter()
        .filter_map(|prepared| Some((prepared.group.key, prepared.group.warp.as_ref()?)))
        .map(|(key, warp)| Ok((key, layer_mesh::compile_top_down(&warp.mesh)?)))
        .collect()
}

pub(super) fn prepare(
    scene: &Scene,
    acquire: impl FnOnce(&[CompositedGroup]) -> Vec<GroupLayer>,
) -> Prepared {
    if scene.groups.is_empty() {
        return Prepared::none();
    }
    let groups = scene.composited_groups();
    if groups.is_empty() {
        return Prepared::none();
    }
    let layers = acquire(&groups);
    let mut prepared = Prepared::none();
    let started = std::time::Instant::now();
    for GroupLayer {
        group,
        layer,
        in_use,
        acquisition,
    } in layers
    {
        if !in_use.has_free_drawable(layer.maximumDrawableCount()) {
            continue;
        }
        let Some(wait) = IMMEDIATE_DRAWABLE_WAIT.checked_sub(started.elapsed()) else {
            break;
        };
        let format = layer.pixelFormat();
        let Some(drawable) = acquisition.acquire(layer, wait) else {
            continue;
        };
        if !drawable_fits(&drawable.texture(), group.pixels, format) {
            continue;
        }
        prepared
            .targets
            .push(gpui_apple::metal_renderer::CompositedTarget {
                index: group.group.index,
                origin: [group.pixels.x as f32, group.pixels.y as f32],
                drawable,
                lease: in_use.lease(),
            });
        prepared.groups.push(group);
    }
    prepared
}

#[cfg(test)]
mod tests {
    use super::*;
    use gpui::{point, size};

    fn scaled(x: f32, y: f32, width: f32, height: f32) -> Bounds<ScaledPixels> {
        Bounds {
            origin: point(ScaledPixels(x), ScaledPixels(y)),
            size: size(ScaledPixels(width), ScaledPixels(height)),
        }
    }

    #[test]
    fn a_group_covers_whole_device_pixels_within_the_window() {
        let window = size(DevicePixels(400), DevicePixels(300));
        assert_eq!(
            PixelRect::covering(scaled(10.5, 20.25, 100., 50.), window),
            Some(PixelRect {
                x: 10,
                y: 20,
                width: 101,
                height: 51,
            })
        );
        assert_eq!(
            PixelRect::covering(scaled(-8., -4., 20., 10.), window),
            Some(PixelRect {
                x: 0,
                y: 0,
                width: 12,
                height: 6,
            })
        );
        assert_eq!(
            PixelRect::covering(scaled(500., 0., 20., 10.), window),
            None
        );
    }

    #[test]
    fn a_withdrawn_container_no_longer_counts_as_placed() {
        let Some(device) = objc2_metal::MTLCreateSystemDefaultDevice() else {
            return;
        };
        let like = CAMetalLayer::new();
        like.setDevice(Some(&device));
        let frame = NSRect::new(NSPoint::new(0., 0.), NSSize::new(400., 300.));
        let host: Retained<NSView> =
            unsafe { msg_send![msg_send![class!(NSView), alloc], initWithFrame: frame] };
        let gpui_view: Retained<NSView> =
            unsafe { msg_send![msg_send![class!(NSView), alloc], initWithFrame: frame] };
        host.addSubview(&gpui_view);
        let window = size(DevicePixels(800), DevicePixels(600));
        let group = CompositedGroup {
            index: 0,
            key: 7,
            bounds: scaled(20., 20., 200., 100.),
            alpha: 0.5,
            effects: vec![7],
            native_views: Vec::new(),
            warp: None,
        };
        let mut composited = CompositedHost::default();
        let prepared = composited.layers_for(std::slice::from_ref(&group), &like, 2., window);
        let groups = prepared
            .into_iter()
            .map(|layer| layer.group)
            .collect::<Vec<_>>();
        let shown = CompositedLayout::new(
            &groups,
            2.,
            [0., 0., 400., 300.],
            composited.preparations(),
            |rect| rect,
        );
        drop(composited.place(&shown, &host, &gpui_view, &[]));
        assert_eq!(composited.placed_keys(), vec![7]);
        let second = CompositedGroup {
            key: 8,
            ..group.clone()
        };
        let planned = |order: [&CompositedGroup; 2], composited: &mut CompositedHost| {
            let groups = composited
                .layers_for(&order.map(Clone::clone), &like, 2., window)
                .into_iter()
                .map(|layer| layer.group)
                .collect::<Vec<_>>();
            let layout = CompositedLayout::new(
                &groups,
                2.,
                [0., 0., 400., 300.],
                composited.preparations(),
                |rect| rect,
            );
            drop(composited.place(&layout, &host, &gpui_view, &[]));
            composited
                .placed_views(&layout)
                .into_iter()
                .map(|(key, _)| key)
                .collect::<Vec<_>>()
        };
        assert_eq!(planned([&group, &second], &mut composited), vec![7, 8]);
        assert_eq!(planned([&second, &group], &mut composited), vec![8, 7]);
        composited.retire_unplaced(&CompositedLayout {
            planned_after: composited.preparations(),
            ..shown.clone()
        });
        assert_eq!(composited.placed_keys(), vec![7]);
        let planned_before_the_next_fade = composited.preparations();
        composited.layers_for(std::slice::from_ref(&group), &like, 2., window);
        let without = CompositedLayout {
            planned_after: planned_before_the_next_fade,
            ..CompositedLayout::default()
        };
        composited.retire_unplaced(&without);
        assert_eq!(composited.keys(), vec![7], "the later fade keeps its layer");
        assert!(
            composited.placed_keys().is_empty(),
            "a withdrawn container is out of the window, so the stacking must be redone"
        );
        assert_eq!(host.subviews().len(), 1);
    }

    #[test]
    fn a_group_drawable_of_another_format_is_not_drawn_into() {
        use objc2_metal::MTLDevice as _;
        let Some(device) = objc2_metal::MTLCreateSystemDefaultDevice() else {
            return;
        };
        let pixels = PixelRect {
            x: 0,
            y: 0,
            width: 64,
            height: 32,
        };
        let texture = |format: MTLPixelFormat, width: usize| {
            let descriptor = objc2_metal::MTLTextureDescriptor::new();
            unsafe {
                descriptor.setWidth(width);
                descriptor.setHeight(32);
            }
            descriptor.setPixelFormat(format);
            descriptor.setUsage(objc2_metal::MTLTextureUsage::RenderTarget);
            device
                .newTextureWithDescriptor(&descriptor)
                .expect("a texture")
        };
        let eight_bit = texture(MTLPixelFormat::BGRA8Unorm, 64);
        let deep = texture(MTLPixelFormat::RGBA16Float, 64);
        let narrow = texture(MTLPixelFormat::RGBA16Float, 32);
        assert!(drawable_fits(&deep, pixels, MTLPixelFormat::RGBA16Float));
        assert!(!drawable_fits(
            &eight_bit,
            pixels,
            MTLPixelFormat::RGBA16Float
        ));
        assert!(!drawable_fits(&deep, pixels, MTLPixelFormat::BGRA8Unorm));
        assert!(!drawable_fits(&narrow, pixels, MTLPixelFormat::RGBA16Float));
    }

    #[test]
    fn a_container_sits_where_its_pixels_are_in_the_host() {
        let pixels = PixelRect {
            x: 20,
            y: 40,
            width: 200,
            height: 100,
        };
        assert_eq!(
            pixels.frame_in_host(2., [0., 0., 400., 300.]),
            [10., 300. - 20. - 50., 100., 50.]
        );
        assert_eq!(
            pixels.frame_in_host(2., [30., 12., 400., 300.]),
            [40., 12. + 300. - 20. - 50., 100., 50.]
        );
        assert_eq!(pixels.frame_in_gpui_view(2., 300.), [10., 230., 100., 50.]);
    }

    #[test]
    fn missing_warped_group_detects_skipped_warp_drawables() {
        let window = size(DevicePixels(200), DevicePixels(200));
        let mut scene = Scene::default();
        assert!(!missing_warped_group(&scene, &Prepared::none(), window));
        let stage = scaled(0., 0., 200., 200.);
        let mesh = LayerMesh {
            rows: 1,
            columns: 1,
            from: std::sync::Arc::from([
                point(0., 0.),
                point(1., 0.),
                point(0., 1.),
                point(1., 1.),
            ]),
            to: std::sync::Arc::from([point(0., 0.), point(1., 0.), point(0., 1.), point(1., 1.)]),
        };
        scene.push_warped_group(
            1.,
            gpui::GroupWarp {
                key: 42,
                stage_bounds: stage,
                clip_radius: 10.,
                mesh,
            },
        );
        scene.insert_primitive(gpui::Quad {
            order: 0,
            border_style: gpui::BorderStyle::Solid,
            bounds: scaled(10., 10., 50., 50.),
            content_mask: gpui::ContentMask { bounds: stage },
            background: gpui::red().into(),
            border_color: gpui::transparent_black(),
            corner_radii: gpui::Corners::default(),
            border_widths: gpui::Edges::default(),
        });
        scene.pop_group();
        scene.finish();
        assert!(scene.has_composited_groups());
        assert!(missing_warped_group(&scene, &Prepared::none(), window));
    }

    #[test]
    fn a_warp_outside_the_window_does_not_hold_its_frame() {
        let stage = scaled(500., 0., 20., 20.);
        let corners: std::sync::Arc<[_]> =
            std::sync::Arc::from([point(0., 0.), point(1., 0.), point(0., 1.), point(1., 1.)]);
        let mut scene = Scene::default();
        scene.push_warped_group(
            1.,
            gpui::GroupWarp {
                key: 42,
                stage_bounds: stage,
                clip_radius: 0.,
                mesh: LayerMesh {
                    rows: 1,
                    columns: 1,
                    from: corners.clone(),
                    to: corners,
                },
            },
        );
        scene.insert_primitive(gpui::Quad {
            order: 0,
            border_style: gpui::BorderStyle::Solid,
            bounds: stage,
            content_mask: gpui::ContentMask { bounds: stage },
            background: gpui::red().into(),
            border_color: gpui::transparent_black(),
            corner_radii: gpui::Corners::default(),
            border_widths: gpui::Edges::default(),
        });
        scene.pop_group();
        scene.finish();
        assert!(scene.has_composited_groups());
        let narrow = size(DevicePixels(400), DevicePixels(300));
        assert!(!missing_warped_group(&scene, &Prepared::none(), narrow));
        let wide = size(DevicePixels(600), DevicePixels(300));
        assert!(missing_warped_group(&scene, &Prepared::none(), wide));
    }
}

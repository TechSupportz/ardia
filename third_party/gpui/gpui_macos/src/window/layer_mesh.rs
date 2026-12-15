use objc2::{
    ffi, msg_send,
    rc::Retained,
    runtime::{AnyClass, AnyObject, Method, Sel},
    sel,
};
use std::{
    cell::{OnceCell, RefCell},
    ffi::{CStr, c_char, c_void},
};

pub(super) const MAX_GRID: u32 = 64;

const FACTORY_ENCODING: &str =
    "@56@0:8Q16r^{CAMeshVertex={CGPoint=dd}{CAPoint3D=ddd}}24Q32r^{CAMeshFace=[4I][4f]}40@48";
const VERTEX_READER_ENCODING: &str = "{CAMeshVertex={CGPoint=dd}{CAPoint3D=ddd}}24@0:8Q16";
const LAYER_PROPERTY: &str = "T@\"CAMeshTransform\",C";

#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct RawVertex {
    from: [f64; 2],
    to: [f64; 3],
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
struct RawFace {
    indices: [u32; 4],
    weights: [f32; 4],
}

type MakeMesh = unsafe extern "C-unwind" fn(
    *const AnyClass,
    Sel,
    usize,
    *const RawVertex,
    usize,
    *const RawFace,
    *const AnyObject,
) -> *mut AnyObject;

type ReadVertex = unsafe extern "C-unwind" fn(*const AnyObject, Sel, usize) -> RawVertex;

unsafe extern "C" {
    fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
}

const RTLD_DEFAULT: *mut c_void = -2isize as *mut c_void;

#[derive(Clone, Copy)]
struct Runtime {
    class: &'static AnyClass,
    make: Sel,
    make_imp: MakeMesh,
    depth: *const AnyObject,
}

thread_local! {
    static RUNTIME: OnceCell<Result<Runtime, &'static str>> = const { OnceCell::new() };
    static SCRATCH: RefCell<(Vec<RawVertex>, (u32, u32), Vec<RawFace>)> =
        const { RefCell::new((Vec::new(), (0, 0), Vec::new())) };
}

pub(super) struct CompiledMesh(Retained<AnyObject>);

fn encoding_of(method: &Method) -> String {
    let text = unsafe { ffi::method_getTypeEncoding(method) };
    if text.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(text) }
        .to_string_lossy()
        .into_owned()
}

fn unqualified(text: &str) -> &str {
    text.trim_start_matches(['r', 'n', 'N', 'o', 'O', 'R', 'V'])
}

fn layer_property_matches() -> bool {
    let Some(layer) = AnyClass::get(c"CALayer") else {
        return false;
    };
    let property = unsafe { ffi::class_getProperty(layer, c"meshTransform".as_ptr()) };
    if property.is_null() {
        return false;
    }
    let attributes = unsafe { ffi::property_getAttributes(property) };
    !attributes.is_null()
        && unsafe { CStr::from_ptr(attributes) }.to_bytes() == LAYER_PROPERTY.as_bytes()
}

fn layer_accessors_match() -> bool {
    let Some(layer) = AnyClass::get(c"CALayer") else {
        return false;
    };
    let setter = layer.instance_method(sel!(setMeshTransform:));
    let getter = layer.instance_method(sel!(meshTransform));
    let (Some(setter), Some(getter)) = (setter, getter) else {
        return false;
    };
    setter.arguments_count() == 3
        && setter
            .argument_type(2)
            .is_some_and(|kind| unqualified(&kind.to_string_lossy()) == "@")
        && unqualified(&setter.return_type().to_string_lossy()) == "v"
        && getter.arguments_count() == 2
        && unqualified(&getter.return_type().to_string_lossy()) == "@"
}

fn inspect() -> Result<Runtime, &'static str> {
    let class = AnyClass::get(c"CAMeshTransform").ok_or("class")?;
    let make = sel!(meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:);
    let method = class.class_method(make).ok_or("selector")?;
    if method.arguments_count() != 7 || encoding_of(method) != FACTORY_ENCODING {
        return Err("encoding");
    }
    if std::mem::size_of::<RawVertex>() != 40 || std::mem::size_of::<RawFace>() != 32 {
        return Err("layout");
    }
    if !layer_accessors_match() || !layer_property_matches() {
        return Err("setter");
    }
    let read = sel!(vertexAtIndex:);
    let reader = class.instance_method(read).ok_or("layout")?;
    if encoding_of(reader) != VERTEX_READER_ENCODING {
        return Err("layout");
    }
    if !class.responds_to(sel!(CA_interpolateValue:byFraction:)) {
        return Err("interpolation");
    }
    let constant = unsafe { dlsym(RTLD_DEFAULT, c"kCADepthNormalizationNone".as_ptr()) };
    if constant.is_null() {
        return Err("constant");
    }
    let depth = unsafe { *constant.cast::<*const AnyObject>() };
    let string = AnyClass::get(c"NSString").ok_or("constant")?;
    if depth.is_null() || !unsafe { msg_send![&*depth, isKindOfClass: string] } {
        return Err("constant");
    }
    let make_imp: MakeMesh = unsafe { std::mem::transmute(method.implementation()) };
    let read_imp: ReadVertex = unsafe { std::mem::transmute(reader.implementation()) };
    let probe = [
        RawVertex {
            from: [0., 0.],
            to: [0.125, 0.25, 0.],
        },
        RawVertex {
            from: [1., 0.],
            to: [0.75, 0.0625, 0.],
        },
        RawVertex {
            from: [0., 1.],
            to: [0.5, 1., 0.],
        },
        RawVertex {
            from: [1., 1.],
            to: [1., 0.875, 0.],
        },
    ];
    let face = RawFace {
        indices: [0, 1, 3, 2],
        weights: [0.; 4],
    };
    let mesh = unsafe { make_imp(class, make, 4, probe.as_ptr(), 1, &face, depth) };
    if mesh.is_null() || !unsafe { msg_send![&*mesh, isKindOfClass: class] } {
        return Err("construction");
    }
    for (index, expected) in probe.iter().enumerate() {
        let back = unsafe { read_imp(mesh, read, index) };
        if back.from != expected.from || back.to[..2] != expected.to[..2] {
            return Err("layout");
        }
    }
    Ok(Runtime {
        class,
        make,
        make_imp,
        depth,
    })
}

fn runtime() -> Result<Runtime, &'static str> {
    RUNTIME.with(|runtime| *runtime.get_or_init(inspect))
}

pub(super) fn unavailable_reason() -> Option<&'static str> {
    runtime().err()
}

fn in_range(value: f64, low: f64, high: f64) -> bool {
    value.is_finite() && (low..=high).contains(&value)
}

fn fill_faces(rows: u32, columns: u32, cached: &mut (u32, u32), faces: &mut Vec<RawFace>) {
    if *cached == (rows, columns) && faces.len() == rows as usize * columns as usize {
        return;
    }
    let stride = columns as usize + 1;
    faces.clear();
    faces.reserve(rows as usize * columns as usize);
    for row in 0..rows as usize {
        for column in 0..columns as usize {
            let a = row * stride + column;
            let d = a + stride;
            faces.push(RawFace {
                indices: [a as u32, a as u32 + 1, d as u32 + 1, d as u32],
                weights: [0.; 4],
            });
        }
    }
    *cached = (rows, columns);
}

fn build_mesh(
    rows: u32,
    columns: u32,
    fill_vertices: impl FnOnce(&mut Vec<RawVertex>) -> Result<(), &'static str>,
) -> Result<CompiledMesh, &'static str> {
    let runtime = runtime()?;
    if rows < 1 || columns < 1 || rows > MAX_GRID || columns > MAX_GRID {
        return Err("invalid");
    }
    SCRATCH.with_borrow_mut(|(vertices, cached, faces)| {
        vertices.clear();
        fill_vertices(vertices)?;
        let count = (rows as usize + 1) * (columns as usize + 1);
        if vertices.len() != count {
            return Err("invalid");
        }
        fill_faces(rows, columns, cached, faces);
        let mesh = unsafe {
            (runtime.make_imp)(
                runtime.class,
                runtime.make,
                vertices.len(),
                vertices.as_ptr(),
                faces.len(),
                faces.as_ptr(),
                runtime.depth,
            )
        };
        if mesh.is_null() || !unsafe { msg_send![&*mesh, isKindOfClass: runtime.class] } {
            return Err("construction");
        }
        let retained = unsafe { Retained::retain(mesh) }.ok_or("construction")?;
        Ok(CompiledMesh(retained))
    })
}

pub(super) fn compile_top_down(mesh: &gpui::LayerMesh) -> Result<CompiledMesh, &'static str> {
    if !mesh.is_valid() {
        return Err("invalid");
    }
    build_mesh(mesh.rows, mesh.columns, |vertices| {
        vertices.reserve(mesh.from.len());
        for (from, to) in mesh.from.iter().zip(mesh.to.iter()) {
            let fx = f64::from(from.x);
            let fy = 1. - f64::from(from.y);
            let tx = f64::from(to.x);
            let ty = 1. - f64::from(to.y);
            if !in_range(fx, -1., 2.)
                || !in_range(fy, -1., 2.)
                || !in_range(tx, -4., 5.)
                || !in_range(ty, -4., 5.)
            {
                return Err("invalid");
            }
            vertices.push(RawVertex {
                from: [fx, fy],
                to: [tx, ty, 0.],
            });
        }
        Ok(())
    })
}

pub(super) fn apply_compiled(layer: &AnyObject, mesh: &CompiledMesh) {
    unsafe {
        let _: () = msg_send![layer, setMeshTransform: &*mesh.0];
    }
}

#[cfg(test)]
pub(super) fn apply(
    layer: &AnyObject,
    rows: u32,
    columns: u32,
    points: &[([f64; 2], [f64; 2])],
) -> Result<(), &'static str> {
    let compiled = build_mesh(rows, columns, |vertices| {
        vertices.reserve(points.len());
        for (from, to) in points {
            if !in_range(from[0], -1., 2.)
                || !in_range(from[1], -1., 2.)
                || !in_range(to[0], -4., 5.)
                || !in_range(to[1], -4., 5.)
            {
                return Err("invalid");
            }
            vertices.push(RawVertex {
                from: *from,
                to: [to[0], to[1], 0.],
            });
        }
        Ok(())
    });
    match compiled {
        Ok(compiled) => {
            apply_compiled(layer, &compiled);
            Ok(())
        }
        Err(reason) => {
            if reason == "construction" {
                clear(layer);
            }
            Err(reason)
        }
    }
}

pub(super) fn clear(layer: &AnyObject) {
    if runtime().is_err() {
        return;
    }
    unsafe {
        let _: () = msg_send![layer, setMeshTransform: std::ptr::null_mut::<AnyObject>()];
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_runtime_passes_its_own_checks_or_names_why_not() {
        match unavailable_reason() {
            None => {}
            Some(reason) => assert!(
                [
                    "class",
                    "selector",
                    "encoding",
                    "layout",
                    "setter",
                    "interpolation",
                    "constant",
                    "construction"
                ]
                .contains(&reason)
            ),
        }
    }

    #[test]
    fn a_mesh_lands_on_a_layer_and_clears() {
        if unavailable_reason().is_some() {
            return;
        }
        let layer: *mut AnyObject = unsafe { msg_send![objc2::class!(CALayer), layer] };
        let layer = unsafe { &*layer };
        let grid = |u: f64, v: f64| ([u, v], [u * 0.5 + 0.25, v * 0.5 + 0.25]);
        let points = [grid(0., 0.), grid(1., 0.), grid(0., 1.), grid(1., 1.)];
        assert_eq!(apply(layer, 1, 1, &points), Ok(()));
        let shown: *mut AnyObject = unsafe { msg_send![layer, meshTransform] };
        assert!(!shown.is_null());
        clear(layer);
        let shown: *mut AnyObject = unsafe { msg_send![layer, meshTransform] };
        assert!(shown.is_null());
        assert_eq!(apply(layer, 1, 1, &points[..3]), Err("invalid"));
        let far = [([0., 0.], [9., 0.]), points[1], points[2], points[3]];
        assert_eq!(apply(layer, 1, 1, &far), Err("invalid"));
    }
}

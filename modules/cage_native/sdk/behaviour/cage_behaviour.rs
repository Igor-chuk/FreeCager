// MIT. A borrowed view of the attached game node, valid only during the callback.
use std::ffi::{CStr, c_char, c_void};
#[repr(C)]
pub struct CageNode {
    object: *mut c_void,
    read_number: extern "C" fn(*mut c_void,*const c_char,f64)->f64,
    write_number: extern "C" fn(*mut c_void,*const c_char,f64)->bool,
    read_bool: extern "C" fn(*mut c_void,*const c_char,bool)->bool,
    write_bool: extern "C" fn(*mut c_void,*const c_char,bool)->bool,
    read_text: extern "C" fn(*mut c_void,*const c_char,*mut c_char,i64)->i64,
    write_text: extern "C" fn(*mut c_void,*const c_char,*const c_char)->bool,
    move_axis: extern "C" fn(*mut c_void,u32,f64)->bool,
    call_zero: extern "C" fn(*mut c_void,*const c_char)->bool,
}
impl CageNode {
    pub fn number(&self,k:&CStr, fallback:f64)->f64 {(self.read_number)(self.object,k.as_ptr(),fallback)}
    pub fn flag(&self,k:&CStr, fallback:bool)->bool {(self.read_bool)(self.object,k.as_ptr(),fallback)}
    pub fn set_number(&self,k:&CStr,v:f64)->bool {(self.write_number)(self.object,k.as_ptr(),v)}
    pub fn set_bool(&self,k:&CStr,v:bool)->bool {(self.write_bool)(self.object,k.as_ptr(),v)}
    pub fn set_text(&self,k:&CStr,v:&CStr)->bool {(self.write_text)(self.object,k.as_ptr(),v.as_ptr())}
    pub fn text(&self,k:&CStr)->String {
        let n=(self.read_text)(self.object,k.as_ptr(),std::ptr::null_mut(),0);
        if !(0..=1_048_576).contains(&n) { return String::new(); }
        let mut b=vec![0u8;n as usize];
        if n>0 { (self.read_text)(self.object,k.as_ptr(),b.as_mut_ptr().cast(),n); }
        String::from_utf8_lossy(&b).into_owned()
    }
    pub fn move_axis(&self,axis:u32,delta:f64)->bool {(self.move_axis)(self.object,axis,delta)}
    pub fn call(&self,k:&CStr)->bool {(self.call_zero)(self.object,k.as_ptr())}
}
pub const READY:i32=0;
pub const PROCESS:i32=1;
pub const PHYSICS:i32=2;
pub const EXIT:i32=3;

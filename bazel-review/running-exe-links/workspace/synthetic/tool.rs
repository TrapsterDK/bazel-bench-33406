use std::{env, fs, path::Path};

fn read(dir: &Path, name: &str, files: &mut Vec<(String, Vec<u8>)>) {
    for entry in fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        let name = format!("{name}/{}", path.file_name().unwrap().to_str().unwrap());
        if path.is_dir() {
            read(&path, &name, files);
        } else {
            files.push((name, fs::read(&path).unwrap()));
        }
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut files = Vec::new();
    read(Path::new(&args[2]), "", &mut files);
    files.sort();
    let mut hash = 0xcbf29ce484222325u64;
    for (name, content) in &files {
        for byte in name.bytes().chain(content.iter().copied()) {
            hash = (hash ^ u64::from(byte)).wrapping_mul(0x100000001b3);
        }
    }
    fs::write(&args[1], format!("{} files, {hash:x}\n", files.len())).unwrap();
}

use std::{
    cell::RefCell,
    collections::HashMap,
    hash::{DefaultHasher, Hash, Hasher},
    rc::Rc,
};

/// Values worked out during a render (parsed markdown, a diff's colours),
/// by their input's hash, kept for the next render: what a render did not
/// ask for is dropped when it ends. Interior, as rendering borrows the
/// drawer shared.
pub(super) struct Memo<V> {
    last: RefCell<HashMap<u64, Rc<V>>>,
    this: RefCell<HashMap<u64, Rc<V>>>,
}

impl<V> Default for Memo<V> {
    fn default() -> Self {
        Self { last: Default::default(), this: Default::default() }
    }
}

impl<V> Memo<V> {
    /// The value for `key`, worked out by `make` unless already known.
    pub(super) fn get(&self, key: impl Hash, make: impl FnOnce() -> V) -> Rc<V> {
        let mut h = DefaultHasher::new();
        key.hash(&mut h);
        let key = h.finish();
        let known = self.this.borrow().get(&key).cloned().or_else(|| self.last.borrow().get(&key).cloned());
        let value = known.unwrap_or_else(|| Rc::new(make()));
        self.this.borrow_mut().insert(key, value.clone());
        value
    }

    /// Ends a render: keeps what it asked for, drops the rest.
    pub(super) fn sweep(&self) {
        *self.last.borrow_mut() = self.this.take();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_only_what_the_last_render_asked_for() {
        let memo = Memo::default();
        let made = std::cell::Cell::new(0);
        let get = |key: &str| memo.get(key, || made.set(made.get() + 1));
        get("a");
        get("b");
        memo.sweep();
        get("a");
        get("a");
        assert_eq!(made.get(), 2);
        memo.sweep();
        get("b");
        assert_eq!(made.get(), 3);
    }
}

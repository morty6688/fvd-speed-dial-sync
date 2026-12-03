async function syncFvd(incoming) {
    const name = 'fvd_speeddial';
    const stores = ['groups', 'dials'];
    const findExisting = (await indexedDB.databases()).some(db => db.name === name);
    if (!findExisting) throw new Error('FVD database missing. Open FVD at least once in this profile.');

    const db = await new Promise((resolve, reject) => {
        const request = indexedDB.open(name);
        request.onupgradeneeded = () => request.transaction.abort();
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error);
    });
    const string = value => value == null ? '' : String(value);
    const number = value => Number.isSafeInteger(Number(value)) ? Number(value) : 0;
    const configuredThumb = value => typeof value === 'string' && !/^(data|blob|file|filesystem):/i.test(value) ? value : '';
    const compareKey = (left, right) => left.key < right.key ? -1 : Number(left.key > right.key);
    // Keep comparison stable when browser-specific fields (clicks, cached pixels) change.
    function portable(groups, dials) {
        const groupKeys = new Map(groups.map(row => [Number(row.id), string(row.global_id)]));
        const omitted = dials.filter(row => !row.url && !row.title && !row.group_id && !row.position).length;
        return {omitted, document:{
            version: 1,
            groups: groups.map(row => ({key:string(row.global_id), name:string(row.name), position:number(row.position),
                sync:row.sync == null ? 1 : number(row.sync)})).sort(compareKey),
            dials: dials.filter(row => row.url || row.title || row.group_id || row.position).map(row => ({
                key:string(row.global_id), group:groupKeys.get(Number(row.group_id)) || '', url:string(row.url),
                title:string(row.title), auto_title:string(row.auto_title), display_url:string(row.display_url),
                position:number(row.position), thumb_source_type:string(row.thumb_source_type),
                thumb_url:configuredThumb(row.thumb_url), get_screen_method:string(row.get_screen_method),
                screen_delay:number(row.screen_delay), update_interval:string(row.update_interval),
                previewTitle:string(row.previewTitle), preview_style:string(row.preview_style)
            })).sort(compareKey)
        }};
    }
    // Preserve IDs on this device so preferences and existing previews retain their references.
    function mergeRows(rows, records, build) {
        const old = new Map(rows.filter(row => row.global_id).map(row => [string(row.global_id), row]));
        let nextId = rows.reduce((max, row) => Math.max(max, number(row.id)), 0) + 1;
        return records.map(record => {
            const previous = old.get(record.key);
            const id = previous ? previous.id : nextId++;
            const row = {...previous, ...build(record, previous), id, global_id:record.key};
            if (previous && Object.hasOwn(previous, 'rowid')) row.rowid = id;
            return row;
        });
    }
    function dialFields(dial, previous, groupIds) {
        const {key, group, ...fields} = dial;
        const sameImage = previous && dial.url === previous.url &&
            dial.thumb_source_type === string(previous.thumb_source_type) &&
            dial.thumb_url === configuredThumb(previous.thumb_url) &&
            dial.get_screen_method === string(previous.get_screen_method);
        const localState = sameImage ? {thumb_url:previous.thumb_url ?? ''} : {thumb:dial.thumb_source_type === 'url' ? dial.thumb_url : '',
            screen_maked:0, thumb_width:0, thumb_height:0, thumb_version:0, last_preview_update:0};
        return {clicks:previous?.clicks ?? 0, deny:previous?.deny ?? 0, ...fields, ...localState, group_id:groupIds.get(group)};
    }

    try {
        const transaction = db.transaction(stores, incoming ? 'readwrite' : 'readonly');
        const result = await new Promise((resolve, reject) => {
            let snapshot;
            let error;
            transaction.oncomplete = () => resolve(snapshot);
            transaction.onabort = () => reject(error || transaction.error || new Error('FVD transaction aborted.'));
            const requests = stores.map(store => transaction.objectStore(store).getAll());
            requests[1].onsuccess = () => {
                const [groups, dials] = requests.map(request => request.result);
                try {
                    if (!incoming) {
                        snapshot = portable(groups, dials);
                        return;
                    }
                    const newGroups = mergeRows(groups, incoming.groups, ({name, position, sync}) => ({name, position, sync}));
                    const groupIds = new Map(newGroups.map(row => [row.global_id, row.id]));
                    const newDials = mergeRows(dials, incoming.dials, (dial, previous) => dialFields(dial, previous, groupIds));
                    for (const [index, rows] of [newGroups, newDials].entries()) {
                        const store = transaction.objectStore(stores[index]);
                        store.clear();
                        for (const row of rows) store.put(row);
                    }
                    snapshot = {...portable(newGroups, newDials), before:portable(groups, dials)};
                } catch (caught) {
                    error = caught;
                    transaction.abort();
                }
            };
        });
        return JSON.stringify(result);
    } finally {
        db.close();
    }
}

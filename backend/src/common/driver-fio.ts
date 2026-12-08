// The bank displays one FIO string; do not guess separate name components.
export function normalizeDriverFio(value:unknown):string|null {
    if(typeof value!=='string'||value.length>200||/[\u0000-\u0008\u000e-\u001f\u007f]/.test(value))return null;
    const fio=value.normalize('NFC').trim().replace(/\s+/g,' ');
    const parts=fio.split(' ');
    return fio.length<=100&&parts.length>=3&&parts.length<=8&&parts.every(p=>/^\p{L}[\p{L}\p{M}'’\-]*$/u.test(p))?fio:null;
}

export const DRIVER_FIO_REQUIRED = 'Укажите фамилию, имя и отчество как в удостоверении личности';

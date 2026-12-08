export const PASSWORD_MIN_LENGTH = 6;
export const PASSWORD_MAX_BYTES = 72;
export const PASSWORD_LENGTH_MESSAGE = 'Пароль должен содержать не менее 6 символов и не более 72 байт';

export function isValidNewPassword(value: unknown): value is string {
    return typeof value === 'string' &&
        Buffer.byteLength(value) <= PASSWORD_MAX_BYTES &&
        [...value].length >= PASSWORD_MIN_LENGTH;
}

// Jest tests for the money and text helpers
import { formatInr, parseAmount, greetingFor } from 'c/nexoraFormat';

describe('c/nexoraFormat', () => {
    it('formats rupees with Indian digit grouping', () => {
        expect(formatInr(125000)).toBe('₹1,25,000.00');
        expect(formatInr(4800.5)).toBe('₹4,800.50');
        expect(formatInr(1234567, true)).toBe('₹12,34,567');
        expect(formatInr(undefined)).toBe('₹0.00');
    });

    it('accepts amounts loosely and rejects non-numbers', () => {
        expect(parseAmount(' ₹1,25,000 ')).toBe(125000);
        expect(parseAmount('Rs. 2,500.75')).toBe(2500.75);
        expect(parseAmount('abc')).toBeNaN();
        expect(parseAmount('')).toBeNaN();
        expect(parseAmount(null)).toBeNaN();
        expect(parseAmount('12.345')).toBeNaN();
    });

    it('greets by time of day', () => {
        expect(greetingFor(new Date(2026, 11, 2, 9))).toBe('Good morning');
        expect(greetingFor(new Date(2026, 11, 2, 14))).toBe('Good afternoon');
        expect(greetingFor(new Date(2026, 11, 2, 20))).toBe('Good evening');
        expect(typeof greetingFor()).toBe('string');
    });
});

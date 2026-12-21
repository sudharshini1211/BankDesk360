// nexoraTheme is CSS only. These checks keep the design tokens honest (Nexora design rules brand + motion rules).
const fs = require('fs');
const path = require('path');

const css = fs.readFileSync(path.join(__dirname, '..', 'nexoraTheme.css'), 'utf8');

describe('c/nexoraTheme tokens', () => {
    it('defines the Nexora Bank brand and status colours once', () => {
        ['#0a2540', '#163b63', '#00a6a6', '#007c7c', '#f2b134', '#f4f6f9', '#f8fafc', '#1f2937', '#6b7280', '#e5e7eb',
            '#eef1f5', '#44536a'].forEach((hex) => expect(css).toContain(hex));
    });

    it('maps the brand to the Experience Cloud --dxp-g-* hooks', () => {
        expect(css).toMatch(/--dxp-g-brand:\s*var\(--nx-teal-dark\)/);
        expect(css).toMatch(/--dxp-g-root:\s*var\(--nx-mist\)/);
        expect(css).toMatch(/--dxp-s-text-font-family:\s*var\(--nx-font\)/);
    });

    it('uses the agreed shapes, easing and durations', () => {
        expect(css).toMatch(/--nx-radius:\s*12px/);
        expect(css).toMatch(/--nx-radius-input:\s*8px/);
        expect(css).toContain('cubic-bezier(0.34, 1.56, 0.64, 1)');
        expect(css).toMatch(/--nx-dur-micro:\s*160ms/);
        expect(css).toMatch(/--nx-dur-panel:\s*300ms/);
        expect(css).toContain('scale(0.97)');
    });

    it('turns movement off for reduced motion and never uses linear easing for movement', () => {
        expect(css).toContain('@media (prefers-reduced-motion: reduce)');
        // the only "linear" allowed is the skeleton shimmer (progress-style)
        const linearUses = css.split('\n').filter((line) => line.includes(' linear ') && !line.includes('nx-shimmer'));
        expect(linearUses).toEqual([]);
    });
});

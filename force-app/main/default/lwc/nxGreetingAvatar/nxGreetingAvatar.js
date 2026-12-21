// nxGreetingAvatar - "Good evening, Priya" with a 3D avatar (design 3-Portal-Home).
// The avatar is chosen from the customer's gender (Person Account PersonGender, copied from the application):
//   Female -> female avatar, Male -> male avatar, anything else or empty -> neutral avatar.
// The three avatars are the SVGs from the design, saved as files in the NexoraSiteAssets static resource.
import { LightningElement, api } from 'lwc';
import { assetUrl } from 'c/nxBrand';

const AVATARS = {
    Female: { file: 'avatars/avatar-female.svg', alt: 'Customer avatar (female)' },
    Male: { file: 'avatars/avatar-male.svg', alt: 'Customer avatar (male)' },
    other: { file: 'avatars/avatar-neutral.svg', alt: 'Customer avatar' }
};

export default class NxGreetingAvatar extends LightningElement {
    @api firstName;
    @api gender;
    /** Last login date-time (ISO text from Apex). */
    @api lastLogin;
    /** For tests and previews: the hour to use instead of the current time (0-23). */
    @api hourOverride;

    get avatar() {
        return AVATARS[this.gender] || AVATARS.other;
    }

    get avatarUrl() {
        return assetUrl(this.avatar.file);
    }

    get avatarAlt() {
        return this.avatar.alt;
    }

    /** Good morning before 12, Good afternoon before 17, otherwise Good evening. */
    get greeting() {
        const hour = this.hourOverride !== undefined && this.hourOverride !== null ? Number(this.hourOverride) : new Date().getHours();
        if (hour < 12) {
            return 'Good morning,';
        }
        if (hour < 17) {
            return 'Good afternoon,';
        }
        return 'Good evening,';
    }

    get name() {
        return this.firstName || 'Welcome';
    }

    /** "Last login: 08 Dec 2026, 6:42 pm" (Indian English). */
    get lastLoginText() {
        if (!this.lastLogin) {
            return 'Welcome to Nexora Net Banking';
        }
        const formatted = new Intl.DateTimeFormat('en-IN', {
            day: '2-digit', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit'
        }).format(new Date(this.lastLogin));
        return 'Last login: ' + formatted;
    }
}
